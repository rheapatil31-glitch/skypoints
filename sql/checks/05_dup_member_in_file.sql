-- severity: warn
-- not an error (latest-wins resolves it) but worth knowing about
select member_key, count(*) as rows_in_file, count(distinct country_code) as countries
from stg.member_stg
where file_date = %(file_date)s
group by member_key
having count(*) > 1
