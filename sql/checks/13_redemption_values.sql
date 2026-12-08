-- severity: warn
-- status outside the values we know about, or a txn dated after its own feed
select txn_id, status, txn_date, feed_date
from tgt.member_redemption
where feed_date = %(file_date)s
  and (status not in ('COMPLETED', 'PENDING', 'CANCELLED', 'FAILED')
       or status is null
       or txn_date > feed_date)
