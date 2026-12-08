copy into raw.redemption_raw (v, src_file, src_row_num, src_file_date)
from (
  select $1,
         metadata$filename,
         metadata$file_row_number,
         to_date(regexp_substr(metadata$filename, '[0-9]{8}'), 'YYYYMMDD')
  from @raw.stg_redemption_files
)
pattern = '.*SKYPOINTS_REDEMPTION_<yyyymmdd>[.]json([.]gz)?'
file_format = (format_name = 'raw.ff_redemption_json')
on_error = 'ABORT_STATEMENT';
