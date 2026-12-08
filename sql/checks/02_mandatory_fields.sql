-- severity: error
-- staging should never hold these (they are rejected earlier). belt and braces.
select src_system, src_file, src_row_num
from stg.member_stg
where file_date = %(file_date)s
  and (member_key is null or member_id is null or member_name is null or enrollment_date is null)
