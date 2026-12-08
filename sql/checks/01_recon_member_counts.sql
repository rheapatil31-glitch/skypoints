-- severity: error
-- every detail row in the raw file must end up either staged or rejected
select r.n_raw, s.n_clean, j.n_reject
from (select count(*) as n_raw   from raw.member_profile_raw where rec_type = 'D' and src_file_date = %(file_date)s) r,
     (select count(*) as n_clean from stg.member_stg    where file_date = %(file_date)s) s,
     (select count(*) as n_reject from stg.member_reject where file_date = %(file_date)s) j
where r.n_raw <> s.n_clean + j.n_reject
