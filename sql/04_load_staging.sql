use database skypoints;

-- raw -> stg for one file date, for every member feed at once.
--  * each row is read according to its feed (ref.source_system): date format,
--    and whether the member id is global or only unique within the country file
--  * rows missing a mandatory field, with an unroutable country, an impossible
--    date or extra fields go to stg.member_reject with the reason and the
--    original values
--  * softer problems (ambiguous dates, unknown tier...) load but are tagged in
--    dq_warnings so they can be looked at without blocking the feed
--  * age and stale_member are computed against the file date, not current_date,
--    so re-running an old day gives the same answer
-- re-runnable: it clears its own file_date first.
-- a row from a feed that is missing in ref.source_system drops out of the join
-- on purpose; the count check at the end then fails the run.
create or replace procedure stg.sp_load_member_stg(p_file_date date)
returns varchar
language sql
as
$$
declare
  n_raw    number default 0;
  n_clean  number default 0;
  n_reject number default 0;
  recon_failed exception (-20001, 'raw row count does not match staged + rejected');
begin
  delete from stg.member_stg    where file_date = :p_file_date;
  delete from stg.member_reject where file_date = :p_file_date;

  create or replace temporary table stg.tmp_member_parsed as
  with typed as (
    select
      r.src_file,
      r.src_row_num,
      r.src_file_date                                                      as file_date,
      r.src_system,
      s.id_scope,
      stg.clean_str(r.member_id)                                           as member_id,
      stg.clean_str(r.member_name)                                         as member_name,
      stg.clean_str(r.enrollment_date)                                     as enrollment_raw,
      stg.parse_any_date(stg.clean_str(r.enrollment_date), s.date_fmt)     as enrollment_dt,
      stg.clean_str(r.last_flight_date)                                    as last_flight_raw,
      stg.parse_any_date(stg.clean_str(r.last_flight_date), s.date_fmt)    as last_flight_dt,
      upper(stg.clean_str(r.tier_code))                                    as tier_code,
      stg.clean_str(r.agent_name)                                          as agent_name,
      upper(stg.clean_str(r.state))                                        as state,
      upper(stg.clean_str(r.country))                                      as country_raw,
      -- country comes from the file for the per-country extracts, from the row for the pipe feed
      coalesce(s.country_code, a.country_code)                             as country_code,
      stg.clean_str(r.dob)                                                 as dob_raw,
      stg.parse_any_date(stg.clean_str(r.dob), s.dob_fmt)                  as dob_dt,
      upper(stg.clean_str(r.is_active))                                    as is_active,
      upper(stg.clean_str(r.member_type))                                  as member_type,
      stg.clean_str(r.overflow)                                            as overflow,
      iff(s.date_fmt = 'MDY_COMPACT'
          and (stg.mdy_is_ambiguous(stg.clean_str(r.enrollment_date))
               or stg.mdy_is_ambiguous(stg.clean_str(r.last_flight_date))), true, false)
                                                                           as date_ambiguous
    from raw.member_profile_raw r
    join ref.source_system s       on s.src_system  = r.src_system
    left join ref.country_alias a  on a.source_code = upper(stg.clean_str(r.country))
    where r.rec_type = 'D'
      and r.src_file_date = :p_file_date
  ),
  derived as (
    select
      t.*,
      ti.tier_code as tier_known,
      iff(t.id_scope = 'COUNTRY', t.country_code || '-' || t.member_id, t.member_id) as member_key,
      datediff('year', t.dob_dt, t.file_date)
        - iff(dateadd('year', datediff('year', t.dob_dt, t.file_date), t.dob_dt) > t.file_date, 1, 0)
                                                                           as age,
      iff(t.last_flight_dt is null
          or datediff('day', t.last_flight_dt, t.file_date) > 90, 'Y', 'N') as stale_member
    from typed t
    left join ref.tier ti on ti.tier_code = t.tier_code
  )
  select
    d.*,
    array_to_string(array_construct_compact(
      iff(d.member_id is null,                 'MEMBER_ID_MISSING', null),
      iff(length(d.member_id) > 18,            'MEMBER_ID_TOO_LONG', null),
      iff(d.member_name is null,               'MEMBER_NAME_MISSING', null),
      iff(length(d.member_name) > 255,         'MEMBER_NAME_TOO_LONG', null),
      iff(d.enrollment_dt is null,             'ENROLLMENT_DATE_MISSING_OR_INVALID', null),
      iff(d.country_code is null,              'COUNTRY_UNMAPPED', null),
      iff(d.overflow is not null,              'TOO_MANY_FIELDS', null)
    ), ',') as reject_reasons,
    nullif(array_to_string(array_construct_compact(
      iff(d.last_flight_raw is not null and d.last_flight_dt is null, 'LAST_FLIGHT_DATE_INVALID', null),
      iff(d.last_flight_dt < d.enrollment_dt,  'FLIGHT_BEFORE_ENROLLMENT', null),
      iff(d.last_flight_dt > d.file_date,      'FLIGHT_DATE_IN_FUTURE', null),
      iff(d.dob_raw is not null and d.dob_dt is null, 'DOB_INVALID', null),
      iff(d.dob_dt > d.file_date,              'DOB_IN_FUTURE', null),
      iff(d.age > 120,                         'AGE_OVER_120', null),
      iff(d.date_ambiguous,                    'DATE_AMBIGUOUS', null),
      iff(d.is_active is not null and d.is_active not in ('A', 'I'), 'ACTIVE_FLAG_UNEXPECTED', null),
      iff(d.member_type is not null and d.member_type not in ('I', 'C'), 'MEMBER_TYPE_UNEXPECTED', null),
      iff(d.tier_code is not null and d.tier_known is null, 'TIER_UNKNOWN', null)
    ), ','), '') as dq_warnings
  from derived d;

  insert into stg.member_stg
    (file_date, src_system, src_file, src_row_num, member_key, member_id, member_name,
     enrollment_date, last_flight_date, tier_code, agent_name, state, country_raw,
     country_code, post_code, dob, is_active, member_type, age, stale_member, dq_warnings)
  select
     file_date, src_system, src_file, src_row_num, member_key, member_id, member_name,
     enrollment_dt, last_flight_dt, tier_code, agent_name, state, country_raw,
     country_code, null, dob_dt, is_active, member_type, age, stale_member, dq_warnings
  from stg.tmp_member_parsed
  where reject_reasons = '';

  insert into stg.member_reject (file_date, src_system, src_file, src_row_num, reject_reasons, raw_record)
  select
     file_date, src_system, src_file, src_row_num, reject_reasons,
     object_construct_keep_null(
       'member_id', member_id, 'member_name', member_name,
       'enrollment_date', enrollment_raw, 'last_flight_date', last_flight_raw,
       'tier_code', tier_code, 'agent_name', agent_name, 'state', state,
       'country', country_raw, 'dob', dob_raw, 'is_active', is_active,
       'member_type', member_type, 'overflow', overflow)
  from stg.tmp_member_parsed
  where reject_reasons <> '';

  select count(*) into :n_raw from raw.member_profile_raw
   where rec_type = 'D' and src_file_date = :p_file_date;
  select count(*) into :n_clean  from stg.member_stg    where file_date = :p_file_date;
  select count(*) into :n_reject from stg.member_reject where file_date = :p_file_date;

  if (n_raw <> n_clean + n_reject) then
    raise recon_failed;
  end if;

  return 'member_stg ' || to_varchar(p_file_date) || ': raw=' || n_raw
         || ' clean=' || n_clean || ' rejected=' || n_reject;
end;
$$;
