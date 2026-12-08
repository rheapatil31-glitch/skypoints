-- severity: warn
-- codes we could not route. add them to ref.country_alias and reprocess the day.
select raw_record:country::varchar as country_code_in_file, count(*) as n
from stg.member_reject
where file_date = %(file_date)s
  and contains(reject_reasons, 'COUNTRY_UNMAPPED')
group by 1
