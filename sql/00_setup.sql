-- one-time setup per environment
create database if not exists skypoints;
use database skypoints;

create schema if not exists raw;    -- files as they arrived, everything varchar
create schema if not exists stg;    -- typed, validated, derived columns
create schema if not exists ref;    -- small lookup tables
create schema if not exists tgt;    -- per-country member tables + redemptions
create schema if not exists mart;   -- views for consumers

-- records start with a pipe, so $1 is always empty and the record type is $2.
-- error_on_column_count_mismatch is off on purpose: we read $13 as "overflow"
-- and reject rows that have more fields than the layout says.
create file format if not exists raw.ff_member_pipe
  type = csv
  field_delimiter = '|'
  skip_blank_lines = true
  trim_space = true
  error_on_column_count_mismatch = false;

create file format if not exists raw.ff_redemption_json
  type = json
  strip_outer_array = true;   -- works for ndjson and for one big array

-- internal stages for now. in prod these become external stages on the bucket
-- the source system writes to (needs a storage integration).
create stage if not exists raw.stg_member_files     file_format = raw.ff_member_pipe;
create stage if not exists raw.stg_redemption_files file_format = raw.ff_redemption_json;

-- the three country extracts (AUS, USA, IND) are plain csv with a header row.
-- the file may start with a UTF-8 BOM; it sits in the header line, which is skipped.
create file format if not exists raw.ff_country_csv
  type = csv
  field_delimiter = ','
  skip_header = 1
  field_optionally_enclosed_by = '"'
  trim_space = true
  error_on_column_count_mismatch = false;

create stage if not exists raw.stg_country_files file_format = raw.ff_country_csv;
