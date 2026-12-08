-- severity: warn
select reject_reasons, count(*) as n
from stg.redemption_reject
where feed_date = %(file_date)s
group by 1
