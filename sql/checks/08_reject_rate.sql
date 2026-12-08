-- severity: error
-- more than 1% rejected usually means the source changed something, not that
-- 1% of members suddenly have bad data. threshold is a guess, tune it.
select n_reject, n_total, round(100 * n_reject / n_total, 2) as pct_rejected
from (
  select (select count(*) from stg.member_reject where file_date = %(file_date)s) as n_reject,
         (select count(*) from raw.member_profile_raw where rec_type = 'D' and src_file_date = %(file_date)s) as n_total
)
where n_total > 0 and n_reject / n_total > 0.01
