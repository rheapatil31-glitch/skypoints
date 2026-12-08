-- severity: warn
select w.value::varchar as warning, count(*) as n
from stg.member_stg s,
     lateral split_to_table(s.dq_warnings, ',') w
where s.file_date = %(file_date)s
group by 1
order by n desc
