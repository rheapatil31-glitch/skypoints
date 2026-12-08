-- severity: error
-- one row per member_key across ALL country tables. this also catches a member
-- who was loaded into a new country without being removed from the old one.
select member_key, count(*) as copies, listagg(country_code, ',') as countries
from tgt.v_member_all
group by member_key
having count(*) > 1
