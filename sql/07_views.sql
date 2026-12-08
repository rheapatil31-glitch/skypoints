use database skypoints;

-- redemptions only carry member_id, which matches member_key for members from
-- the pipe feed (id_scope GLOBAL). Members from the per-country extracts have
-- country-scoped keys, so a bare id like '1' deliberately does not join to
-- them: it could be any of three different people.
-- the profile itself lives in one of N country
-- tables. xref tells us which one; v_member_all is the union for when we
-- don't care. LEFT joins on purpose: a redemption can arrive before its member
-- profile does and we don't want to lose it.
create or replace view mart.v_redemption_enriched as
select
  r.txn_id,
  r.txn_date,
  r.partner,
  r.miles_redeemed,
  r.status,
  r.member_id,
  x.country_code,
  m.member_name,
  m.tier_code,
  m.is_active,
  m.stale_member,
  (m.member_key is null) as profile_missing
from tgt.member_redemption r
left join tgt.member_country_xref x on x.member_key = r.member_id
left join tgt.v_member_all m        on m.member_key = r.member_id;

-- e.g. completed miles by country and tier, last 30 days:
--   select country_code, tier_code, sum(miles_redeemed)
--   from mart.v_redemption_enriched
--   where status = 'COMPLETED' and txn_date >= dateadd('day', -30, current_date)
--   group by 1, 2;
