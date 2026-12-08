use database skypoints;

create table if not exists ref.country (
  country_code  char(3)      not null,   -- ISO 3166 alpha-3
  country_name  varchar(60)  not null,
  target_table  varchar(60)  not null,   -- table in tgt that holds this country
  constraint pk_country primary key (country_code)
);

-- the feed mixes ISO codes with its own (PHIL, AU), so we map instead of trusting it
create table if not exists ref.country_alias (
  source_code   varchar(5)   not null,
  country_code  char(3)      not null,
  constraint pk_country_alias primary key (source_code)
);

create table if not exists ref.tier (
  tier_code  varchar(5) not null,
  tier_name  varchar(30),
  constraint pk_tier primary key (tier_code)
);

-- one row per feed we ingest. Tells staging how to read that feed's dates and
-- whether its member ids can be trusted across countries.
--   country_code null  -> the country is a column inside the file
--   id_scope GLOBAL    -> member_id is unique across the whole program
--   id_scope COUNTRY   -> member_id is only unique inside that country's file.
--                         The AUS, USA and IND extracts all use ids 1, 2, 3 for
--                         different people, so they have to be namespaced.
create table if not exists ref.source_system (
  src_system   varchar(20) not null,
  country_code char(3),
  date_fmt     varchar(20) not null,   -- enrollment and flight dates
  dob_fmt      varchar(20) not null,
  id_scope     varchar(10) not null,
  constraint pk_source_system primary key (src_system)
);

-- seed data, safe to re-run
truncate table ref.country;
insert into ref.country values
  ('USA', 'United States', 'TABLE_USA'),
  ('IND', 'India',         'TABLE_INDIA'),
  ('PHL', 'Philippines',   'TABLE_PHILIPPINES'),
  ('CAN', 'Canada',        'TABLE_CANADA'),
  ('AUS', 'Australia',     'TABLE_AUSTRALIA');

truncate table ref.country_alias;
insert into ref.country_alias values
  ('USA', 'USA'), ('IND', 'IND'), ('PHIL', 'PHL'), ('PHL', 'PHL'),
  ('CAN', 'CAN'), ('AU',  'AUS'), ('AUS',  'AUS');

truncate table ref.tier;
insert into ref.tier values ('GLD', 'Gold'), ('SLV', 'Silver'), ('PLT', 'Platinum');

truncate table ref.source_system;
insert into ref.source_system values
  ('PROFILE_FEED', null,  'YYYYMMDD',    'DDMMYYYY',    'GLOBAL'),
  ('AUS',          'AUS', 'ISO',         'ISO',         'COUNTRY'),
  ('USA',          'USA', 'MDY_COMPACT', 'MDY_COMPACT', 'COUNTRY'),
  ('IND',          'IND', 'MDY_SLASH',   'MDY_SLASH',   'COUNTRY');
