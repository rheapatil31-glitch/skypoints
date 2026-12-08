-- columns: ID, Name, DOB, TierCode, EnrollmentDate, Individual or Corporate, Flight Date
copy into raw.member_profile_raw
  (src_system, rec_type, member_id, member_name, dob, tier_code, enrollment_date, member_type,
   last_flight_date, src_file, src_row_num, src_file_date)
from (
  select 'IND', 'D', $1, $2, $3, $4, $5, $6, $7,
         metadata$filename, metadata$file_row_number, to_date('<business_date>')
  from @raw.stg_country_files
)
pattern = '.*IND[.]csv'
file_format = (format_name = 'raw.ff_country_csv')
on_error = 'ABORT_STATEMENT';
