from datetime import date

import pytest

from skypoints.preflight import business_date, check_header, lint_member_file, split_record

HEADER = "|H|Member_Name|Member_Id|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|DOB|Is_Active\n"


def write(tmp_path, *rows):
    p = tmp_path / "SKYPOINTS_MEMBER_20240115.dat"
    p.write_text(HEADER + "".join(r + "\n" for r in rows))
    return str(p)


def test_business_date_from_name():
    assert business_date("SKYPOINTS_MEMBER_20240115.dat", "member") == date(2024, 1, 15)
    assert business_date("SKYPOINTS_REDEMPTION_20240115.json.gz", "redemption") == date(2024, 1, 15)


@pytest.mark.parametrize("name", ["members.dat", "SKYPOINTS_MEMBER_2024-01-15.dat", "SKYPOINTS_MEMBER_20240115.csv"])
def test_bad_file_name(name):
    with pytest.raises(ValueError):
        business_date(name, "member")


def test_split_record_drops_leading_empty():
    assert split_record("|D|Elena|1\n") == ["D", "Elena", "1"]


def test_header_ok_and_wrong_width():
    assert check_header(HEADER) == []
    assert check_header(HEADER.replace("|Is_Active", "|Is_Active|Post_Code"))


def test_sample_file_is_clean():
    rep = lint_member_file("data/SKYPOINTS_MEMBER_20240115.dat")
    assert rep.detail_rows == 5
    assert rep.ok


def test_missing_mandatory_and_bad_dates(tmp_path):
    path = write(
        tmp_path,
        "|D||223460|20101012|20121013|GLD|Sam|CA|USA|03051985|A",
        "|D|Ann|223461|2010-10-12|20121013|GLD|Sam|CA|USA|03051985|A",
        "|D|Bob|223462|20101012|20121013|GLD|Sam|CA|USA|31021985|A",
    )
    msgs = [m for _, m in lint_member_file(path).issues]
    assert any("name is empty" in m for m in msgs)
    assert any("enrollment date" in m for m in msgs)
    assert any("dob" in m for m in msgs)


def test_too_many_fields(tmp_path):
    path = write(tmp_path, "|D|Ann|223461|20101012|20121013|GLD|Sam|CA|USA|03051985|A|extra")
    assert any("11 fields" in m for _, m in lint_member_file(path).issues)


def test_dob_without_leading_zero_is_accepted(tmp_path):
    path = write(tmp_path, "|D|Ann|223461|20101012|20121013|GLD|Sam|CA|USA|3051985|A")
    assert lint_member_file(path).ok
