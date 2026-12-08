-- severity: error
select x.member_key, x.country_code as xref_country, m.country_code as table_country
from tgt.member_country_xref x
left join tgt.v_member_all m on m.member_key = x.member_key
where m.member_key is null
   or m.country_code <> x.country_code
