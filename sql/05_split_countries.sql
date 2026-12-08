use database skypoints;

-- stg.member_stg -> one table per country.
--
-- everything is keyed on member_key, not member_id. For the pipe feed they are
-- the same. For the AUS/USA/IND extracts the key carries the country, so
-- id 1 in Australia and id 1 in India stay two different members. The flip
-- side: those extracts cannot show a member moving country, because we have
-- no way to tell it is the same person. Only the pipe feed can.
--
-- "latest record wins", in this order:
--   1. newest file date
--   2. newest last_flight_date (the source gives us no update timestamp)
--   3. later row in the file
-- The same rule is applied across days via tgt.member_country_xref: a record
-- from a file older than the one we already applied is ignored, so a late
-- arriving file can't drag someone back to a previous country.
--
-- Moves: delete from the old country table first, then merge into the new one,
-- then move the xref pointer last. If it dies halfway, rerunning the same date
-- finishes the job because the xref still points at the old country.
create or replace procedure tgt.sp_split_members(p_file_date date)
returns varchar
language sql
as
$$
declare
  stmt       varchar;
  n_accepted number default 0;
  n_moved    number default 0;
  n_skipped  number default 0;
begin
  call tgt.sp_ensure_country_tables();

  create or replace temporary table tgt.tmp_member_latest as
  select *
  from stg.member_stg
  where file_date = :p_file_date
  qualify row_number() over (
            partition by member_key
            order by last_flight_date desc nulls last, src_row_num desc) = 1;

  create or replace temporary table tgt.tmp_member_accept as
  select l.*, x.country_code as prev_country
  from tgt.tmp_member_latest l
  left join tgt.member_country_xref x on x.member_key = l.member_key
  where x.member_key is null
     or l.file_date >= x.src_file_date;

  select count(*), count_if(prev_country is not null and prev_country <> country_code)
    into :n_accepted, :n_moved
    from tgt.tmp_member_accept;

  select count(*) into :n_skipped
    from tgt.tmp_member_latest l
    join tgt.member_country_xref x on x.member_key = l.member_key
   where l.file_date < x.src_file_date;

  -- 1. remove movers from the country they left
  let c_old cursor for
    select distinct c.country_code, c.target_table
    from tgt.tmp_member_accept a
    join ref.country c on c.country_code = a.prev_country
    where a.prev_country <> a.country_code;

  for rec in c_old do
    stmt := 'delete from tgt.' || rec.target_table || ' t using tgt.tmp_member_accept a '
         || 'where t.member_key = a.member_key and a.prev_country = ''' || rec.country_code || ''' '
         || 'and a.country_code <> a.prev_country';
    execute immediate :stmt;
  end for;

  -- 2. upsert into each destination country
  let c_new cursor for
    select c.country_code, c.target_table
    from ref.country c
    where c.country_code in (select country_code from tgt.tmp_member_accept);

  for rec in c_new do
    stmt := 'merge into tgt.' || rec.target_table || ' t '
         || 'using (select * from tgt.tmp_member_accept where country_code = ''' || rec.country_code || ''') s '
         || 'on t.member_key = s.member_key '
         || 'when matched then update set '
         ||   't.member_id = s.member_id, t.member_name = s.member_name, t.enrollment_date = s.enrollment_date, '
         ||   't.last_flight_date = s.last_flight_date, t.tier_code = s.tier_code, '
         ||   't.agent_name = s.agent_name, t.state = s.state, t.country_code = s.country_code, '
         ||   't.post_code = s.post_code, t.dob = s.dob, t.age = s.age, t.is_active = s.is_active, '
         ||   't.member_type = s.member_type, t.stale_member = s.stale_member, '
         ||   't.src_system = s.src_system, t.src_file_date = s.file_date, '
         ||   't.src_file = s.src_file, t.updated_at = current_timestamp() '
         || 'when not matched then insert '
         ||   '(member_key, member_id, member_name, enrollment_date, last_flight_date, tier_code, agent_name, state, '
         ||   'country_code, post_code, dob, age, is_active, member_type, stale_member, src_system, src_file_date, src_file) '
         ||   'values (s.member_key, s.member_id, s.member_name, s.enrollment_date, s.last_flight_date, s.tier_code, '
         ||   's.agent_name, s.state, s.country_code, s.post_code, s.dob, s.age, s.is_active, '
         ||   's.member_type, s.stale_member, s.src_system, s.file_date, s.src_file)';
    execute immediate :stmt;
  end for;

  -- 3. point the xref at the new country
  merge into tgt.member_country_xref x
  using tgt.tmp_member_accept a on x.member_key = a.member_key
  when matched then update set
    x.country_code = a.country_code, x.src_file_date = a.file_date, x.updated_at = current_timestamp()
  when not matched then insert (member_key, country_code, src_file_date)
    values (a.member_key, a.country_code, a.file_date);

  return 'split ' || to_varchar(p_file_date) || ': applied=' || n_accepted
         || ' moved_country=' || n_moved || ' ignored_as_older=' || n_skipped;
end;
$$;
