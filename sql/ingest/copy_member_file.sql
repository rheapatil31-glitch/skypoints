-- <yyyymmdd> is replaced by the pipeline after it validates the value
copy into raw.member_profile_raw
  (src_system, rec_type, member_name, member_id, enrollment_date, last_flight_date, tier_code,
   agent_name, state, country, dob, is_active, overflow,
   src_file, src_row_num, src_file_date)
from (
  select 'PROFILE_FEED', $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13,
         metadata$filename,
         metadata$file_row_number,
         to_date(regexp_substr(metadata$filename, '[0-9]{8}'), 'YYYYMMDD')
  from @raw.stg_member_files
)
pattern = '.*SKYPOINTS_MEMBER_<yyyymmdd>[.]dat([.]gz)?'
file_format = (format_name = 'raw.ff_member_pipe')
on_error = 'ABORT_STATEMENT';
