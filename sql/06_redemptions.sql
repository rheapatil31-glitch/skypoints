use database skypoints;

-- one row per redemption transaction (txn_id). Status changes over time
-- (PENDING -> COMPLETED) so the table holds the latest version of each txn.
create table if not exists tgt.member_redemption (
  txn_id          varchar(40)  not null,
  member_id       varchar(18)  not null,
  txn_date        date         not null,
  partner         varchar(100),
  miles_redeemed  number(12,0) not null,
  status          varchar(20),
  feed_date       date         not null,
  src_file        varchar,
  updated_at      timestamp_ntz not null default current_timestamp(),
  constraint pk_redemption primary key (txn_id)
)
cluster by (txn_date);

-- one JSON document per member per day, redemptions is an array -> one row per
-- element via LATERAL FLATTEN. A member with an empty array produces no rows.
create or replace procedure stg.sp_load_redemption(p_feed_date date)
returns varchar
language sql
as
$$
declare
  n_good   number default 0;
  n_reject number default 0;
begin
  delete from stg.redemption_reject where feed_date = :p_feed_date;

  create or replace temporary table stg.tmp_redemption_flat as
  with flat as (
    select
      r.src_file,
      r.src_row_num,
      r.src_file_date                                          as feed_date,
      stg.parse_date(r.v:feed_date::varchar, 'YYYYMMDD')       as payload_feed_date,
      nullif(trim(r.v:member_id::varchar), '')                 as member_id,
      nullif(trim(f.value:txn_id::varchar), '')                as txn_id,
      stg.parse_date(f.value:txn_date::varchar, 'YYYYMMDD')    as txn_date,
      nullif(trim(f.value:partner::varchar), '')               as partner,
      try_to_decimal(f.value:miles_redeemed::varchar, 18, 2)   as miles,
      upper(nullif(trim(f.value:status::varchar), ''))         as status,
      f.value                                                  as raw_txn
    from raw.redemption_raw r,
         lateral flatten(input => r.v:redemptions) f
    where r.src_file_date = :p_feed_date
  )
  select
    fl.*,
    array_to_string(array_construct_compact(
      iff(fl.txn_id is null,       'TXN_ID_MISSING', null),
      iff(fl.member_id is null,    'MEMBER_ID_MISSING', null),
      iff(fl.txn_date is null,     'TXN_DATE_INVALID', null),
      iff(fl.miles is null or fl.miles <= 0 or fl.miles <> trunc(fl.miles), 'MILES_INVALID', null)
    ), ',') as reject_reasons
  from flat fl;

  insert into stg.redemption_reject (feed_date, src_file, src_row_num, reject_reasons, raw_record)
  select feed_date, src_file, src_row_num, reject_reasons,
         object_construct_keep_null('member_id', member_id, 'txn', raw_txn)
  from stg.tmp_redemption_flat
  where reject_reasons <> '';

  -- same txn can show up again with a new status; newest feed wins
  merge into tgt.member_redemption t
  using (
    select txn_id, member_id, txn_date, partner, miles::number(12,0) as miles_redeemed,
           status, feed_date, src_file
    from stg.tmp_redemption_flat
    where reject_reasons = ''
    qualify row_number() over (partition by txn_id order by feed_date desc, src_row_num desc) = 1
  ) s
  on t.txn_id = s.txn_id
  when matched and s.feed_date >= t.feed_date then update set
    t.member_id = s.member_id, t.txn_date = s.txn_date, t.partner = s.partner,
    t.miles_redeemed = s.miles_redeemed, t.status = s.status,
    t.feed_date = s.feed_date, t.src_file = s.src_file, t.updated_at = current_timestamp()
  when not matched then insert
    (txn_id, member_id, txn_date, partner, miles_redeemed, status, feed_date, src_file)
    values (s.txn_id, s.member_id, s.txn_date, s.partner, s.miles_redeemed, s.status,
            s.feed_date, s.src_file);

  select count(*) into :n_good   from stg.tmp_redemption_flat where reject_reasons = '';
  select count(*) into :n_reject from stg.tmp_redemption_flat where reject_reasons <> '';

  return 'redemptions ' || to_varchar(p_feed_date) || ': valid=' || n_good || ' rejected=' || n_reject;
end;
$$;
