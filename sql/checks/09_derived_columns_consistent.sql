-- severity: error
select member_id, dob, last_flight_date, age, stale_member
from stg.member_stg
where file_date = %(file_date)s
  and (
    stale_member <> iff(last_flight_date is null or datediff('day', last_flight_date, file_date) > 90, 'Y', 'N')
    or age <> datediff('year', dob, file_date)
              - iff(dateadd('year', datediff('year', dob, file_date), dob) > file_date, 1, 0)
  )
