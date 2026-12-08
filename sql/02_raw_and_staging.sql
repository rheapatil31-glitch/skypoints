use database skypoints;

-- ---------- raw / landing ----------
-- one landing table for every member feed. every column is varchar so a bad
-- value can never fail the load. src_system says which feed a row came from and
-- therefore how to read it (see ref.source_system).
-- header rows of the pipe feed land too (rec_type = 'H') and are filtered later.
create table if not exists raw.member_profile_raw (
  src_system       varchar(20) not null,
  rec_type         varchar(1),
  member_name      varchar,
  member_id        varchar,
  enrollment_date  varchar,
  last_flight_date varchar,
  tier_code        varchar,
  agent_name       varchar,
  state            varchar,
  country          varchar,
  dob              varchar,
  is_active        varchar,
  member_type      varchar,        -- Individual / Corporate, India file only
  overflow         varchar,        -- anything past the 10th field (pipe feed)
  src_file         varchar not null,
  src_row_num      number  not null,
  src_file_date    date    not null,
  loaded_at        timestamp_ntz not null default current_timestamp()
);

create table if not exists raw.redemption_raw (
  v              variant not null,
  src_file       varchar not null,
  src_row_num    number  not null,
  src_file_date  date    not null,
  loaded_at      timestamp_ntz not null default current_timestamp()
);

-- ---------- helpers for reading messy values ----------
-- 'NULL', 'N/A' and blanks come through as text in some extracts
create or replace function stg.clean_str(s varchar)
returns varchar
as
$$
  iff(upper(trim(s)) in ('', 'NULL', 'N/A'), null, trim(s))
$$;

-- fixed width strings (YYYYMMDD, DDMMYYYY). try_to_date alone is too forgiving
-- with short input, hence the length check.
create or replace function stg.parse_date(s varchar, fmt varchar)
returns date
as
$$
  iff(regexp_like(trim(s), '[0-9]+') and length(trim(s)) = length(fmt),
      try_to_date(trim(s), fmt),
      null)
$$;

create or replace function stg.parse_iso(s varchar)
returns date
as
$$
  iff(regexp_like(trim(s), '[0-9]{4}-[0-9]{2}-[0-9]{2}'), try_to_date(trim(s), 'YYYY-MM-DD'), null)
$$;

-- 6/15/2022 and 1/1/2022. month first: 8/13/1982 can only be read that way, and
-- every other value in the India file is consistent with it.
create or replace function stg.parse_mdy_slash(s varchar)
returns date
as
$$
  iff(regexp_like(trim(s), '[0-9]{1,2}/[0-9]{1,2}/[0-9]{4}'),
      try_to_date(split_part(trim(s), '/', 3) || '-'
                  || lpad(split_part(trim(s), '/', 1), 2, '0') || '-'
                  || lpad(split_part(trim(s), '/', 2), 2, '0'), 'YYYY-MM-DD'),
      null)
$$;

-- US file: month and day without separators or padding. 6152022, 12282021.
-- With 7 digits there are two readings, M+DD or MM+D (1052022 is 5 Jan or 10 May).
-- Candidate A reads the first digit as the month, candidate B the first two.
create or replace function stg.mdy_cand_a(s varchar)
returns date
as
$$
  iff(regexp_like(trim(s), '[0-9]{7}'),
      try_to_date(right(trim(s), 4) || '-0' || substr(trim(s), 1, 1) || '-' || substr(trim(s), 2, 2), 'YYYY-MM-DD'),
      null)
$$;

create or replace function stg.mdy_cand_b(s varchar)
returns date
as
$$
  iff(regexp_like(trim(s), '[0-9]{7}'),
      try_to_date(right(trim(s), 4) || '-' || substr(trim(s), 1, 2) || '-0' || substr(trim(s), 3, 1), 'YYYY-MM-DD'),
      null)
$$;

-- when both readings are real dates we pick A and flag the value as ambiguous.
-- the only real fix is the source sending padded or ISO dates.
create or replace function stg.parse_mdy_compact(s varchar)
returns date
as
$$
  case
    when regexp_like(trim(s), '[0-9]{6}')
      then try_to_date(right(trim(s), 4) || '-0' || substr(trim(s), 1, 1) || '-0' || substr(trim(s), 2, 1), 'YYYY-MM-DD')
    when regexp_like(trim(s), '[0-9]{7}')
      then coalesce(stg.mdy_cand_a(s), stg.mdy_cand_b(s))
    when regexp_like(trim(s), '[0-9]{8}')
      then try_to_date(right(trim(s), 4) || '-' || substr(trim(s), 1, 2) || '-' || substr(trim(s), 3, 2), 'YYYY-MM-DD')
  end
$$;

create or replace function stg.mdy_is_ambiguous(s varchar)
returns boolean
as
$$
  stg.mdy_cand_a(s) is not null and stg.mdy_cand_b(s) is not null
$$;

-- one entry point; fmt comes from ref.source_system
create or replace function stg.parse_any_date(s varchar, fmt varchar)
returns date
as
$$
  case fmt
    when 'ISO'         then stg.parse_iso(s)
    when 'MDY_SLASH'   then stg.parse_mdy_slash(s)
    when 'MDY_COMPACT' then stg.parse_mdy_compact(s)
    -- an earlier numeric cast ate the leading zero (3051985), so pad it back
    when 'DDMMYYYY'    then stg.parse_date(lpad(trim(s), 8, '0'), 'DDMMYYYY')
    else stg.parse_date(s, fmt)
  end
$$;

-- ---------- staging ----------
-- member_key is what makes a member unique. for the pipe feed it is the member
-- id. for the per-country extracts it is COUNTRY-id, because ids there only
-- mean something inside one country.
create table if not exists stg.member_stg (
  file_date        date          not null,
  src_system       varchar(20)   not null,
  src_file         varchar       not null,
  src_row_num      number        not null,
  member_key       varchar(40)   not null,
  member_id        varchar(18)   not null,
  member_name      varchar(255)  not null,
  enrollment_date  date          not null,
  last_flight_date date,
  tier_code        varchar(5),
  agent_name       varchar(255),
  state            varchar(5),
  country_raw      varchar(5),
  country_code     char(3)       not null,
  post_code        number(5,0),            -- in the spec, in no file we have seen
  dob              date,
  is_active        char(1),
  member_type      char(1),                -- I or C, India only
  age              number(3,0),            -- as of file_date, not today
  stale_member     char(1)       not null, -- Y when no flight in 90+ days (or never)
  dq_warnings      varchar,                -- comma separated, null when clean
  loaded_at        timestamp_ntz not null default current_timestamp()
);

create table if not exists stg.member_reject (
  file_date      date    not null,
  src_system     varchar(20),
  src_file       varchar not null,
  src_row_num    number  not null,
  reject_reasons varchar not null,
  raw_record     variant,
  loaded_at      timestamp_ntz not null default current_timestamp()
);

create table if not exists stg.redemption_reject (
  feed_date      date    not null,
  src_file       varchar not null,
  src_row_num    number  not null,
  reject_reasons varchar not null,
  raw_record     variant,
  loaded_at      timestamp_ntz not null default current_timestamp()
);
