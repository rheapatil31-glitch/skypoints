-- severity: warn
-- the same member_id under several countries. fine for COUNTRY scoped feeds
-- (that is why member_key exists) but it means those ids can never be used to
-- join redemptions or to detect a move. if this list is long, ask the source
-- for a program-wide id.
select member_id, count(distinct country_code) as countries,
       listagg(distinct country_code, ',') within group (order by country_code) as in_countries
from tgt.v_member_all
group by member_id
having count(distinct country_code) > 1
