-- severity: warn
-- rows rejected for a date that does not exist (2021-13-13) and rows whose
-- date can be read two ways (1052022). both want a conversation with the source.
select src_system, src_file, src_row_num, reject_reasons as problem, raw_record
from stg.member_reject
where file_date = %(file_date)s
  and contains(reject_reasons, 'DATE')
union all
select src_system, src_file, src_row_num, dq_warnings, null
from stg.member_stg
where file_date = %(file_date)s
  and contains(dq_warnings, 'DATE_AMBIGUOUS')
