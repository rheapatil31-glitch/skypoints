-- columns: Unique ID, Member Name, Tier Type, Date of Birth, Date of Enrollment, Date of Flight
-- the extract has no date in its name, so the business date is supplied by the pipeline
copy into raw.member_profile_raw
  (src_system, rec_type, member_id, member_name, tier_code, dob, enrollment_date, last_flight_date,
   src_file, src_row_num, src_file_date)
from (
  select 'AUS', 'D', $1, $2, $3, $4, $5, $6,
         metadata$filename, metadata$file_row_number, to_date('<business_date>')
  from @raw.stg_country_files
)
pattern = '.*AUS[.]csv'
file_format = (format_name = 'raw.ff_country_csv')
on_error = 'ABORT_STATEMENT';
