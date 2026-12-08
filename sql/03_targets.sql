use database skypoints;

-- one template, one table per country cloned from it, so the shape can't drift.
-- Snowflake doesn't enforce primary keys; uniqueness comes from the MERGE and
-- is verified by sql/checks/03_member_key_unique.sql
create table if not exists tgt.member_template (
  member_key       varchar(40)   not null,   -- see stg.member_stg
  member_id        varchar(18)   not null,   -- as the source sent it
  member_name      varchar(255)  not null,
  enrollment_date  date          not null,
  last_flight_date date,
  tier_code        varchar(5),
  agent_name       varchar(255),
  state            varchar(5),
  country_code     char(3)       not null,
  post_code        number(5,0),
  dob              date,
  age              number(3,0),
  is_active        char(1),
  member_type      char(1),
  stale_member     char(1)       not null,
  src_system       varchar(20)   not null,
  src_file_date    date          not null,
  src_file         varchar,
  updated_at       timestamp_ntz not null default current_timestamp(),
  constraint pk_member primary key (member_key)
);

create table if not exists tgt.table_usa         like tgt.member_template;
create table if not exists tgt.table_india       like tgt.member_template;
create table if not exists tgt.table_philippines like tgt.member_template;
create table if not exists tgt.table_canada      like tgt.member_template;
create table if not exists tgt.table_australia   like tgt.member_template;

-- which country a member currently lives in, and from which file we learned it.
-- lets the split step find the old table when someone moves, without scanning
-- every country table.
create table if not exists tgt.member_country_xref (
  member_key    varchar(40) not null,
  country_code  char(3)     not null,
  src_file_date date        not null,
  updated_at    timestamp_ntz not null default current_timestamp(),
  constraint pk_xref primary key (member_key)
);

-- the all-countries view is generated from ref.country so a new country is
-- one insert plus one call, no hand edited UNION
create or replace procedure tgt.sp_refresh_member_all_view()
returns varchar
language sql
as
$$
declare
  ddl varchar;
begin
  select 'create or replace view tgt.v_member_all as '
         || listagg('select * from tgt.' || target_table, ' union all ')
              within group (order by target_table)
    into :ddl
    from ref.country;
  execute immediate :ddl;
  return ddl;
end;
$$;

create or replace procedure tgt.sp_ensure_country_tables()
returns varchar
language sql
as
$$
declare
  c cursor for select target_table from ref.country;
begin
  for rec in c do
    execute immediate 'create table if not exists tgt.' || rec.target_table
                      || ' like tgt.member_template';
  end for;
  call tgt.sp_refresh_member_all_view();
  return 'ok';
end;
$$;

call tgt.sp_refresh_member_all_view();
