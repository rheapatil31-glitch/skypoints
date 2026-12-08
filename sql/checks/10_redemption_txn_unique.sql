-- severity: error
select txn_id, count(*) as copies
from tgt.member_redemption
group by txn_id
having count(*) > 1
