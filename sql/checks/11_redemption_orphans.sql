-- severity: warn
-- redemptions for members we have no profile for (yet)
select r.member_id, count(*) as txns
from tgt.member_redemption r
left join tgt.member_country_xref x on x.member_id = r.member_id
where r.feed_date = %(file_date)s
  and x.member_id is null
group by r.member_id
