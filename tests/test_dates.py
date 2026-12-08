from datetime import date

import pytest

from skypoints import dates


def test_clean_treats_null_text_as_missing():
    assert dates.clean("NULL") is None
    assert dates.clean(" null ") is None
    assert dates.clean("") is None
    assert dates.clean("Mike") == "Mike"


@pytest.mark.parametrize("raw,expected", [
    ("1997-12-13", date(1997, 12, 13)),
    ("2022-05-11", date(2022, 5, 11)),
    ("2021-13-13", None),            # month 13, straight from the AUS sample
    ("2022-02-30", None),
    ("20220511", None),
])
def test_iso(raw, expected):
    assert dates.parse_iso(raw) == expected


@pytest.mark.parametrize("raw,expected", [
    ("12/1/1998", date(1998, 12, 1)),
    ("8/13/1982", date(1982, 8, 13)),
    ("1/1/2022", date(2022, 1, 1)),
    ("13/1/2000", None),
    ("1-1-2022", None),
])
def test_mdy_slash(raw, expected):
    assert dates.parse_mdy_slash(raw) == expected


@pytest.mark.parametrize("raw,expected,ambiguous", [
    ("6152022", date(2022, 6, 15), False),     # 61/5 is not a month, so only one reading
    ("8202022", date(2022, 8, 20), False),
    ("12282021", date(2021, 12, 28), False),
    ("12302021", date(2021, 12, 30), False),
    ("1052022", date(2022, 1, 5), True),       # 5 Jan or 10 May
    ("1152022", date(2022, 1, 15), True),      # 15 Jan or 11 May
    ("152022", date(2022, 1, 5), False),       # 6 digits: one digit month, one digit day
    ("99999999", None, False),
])
def test_mdy_compact(raw, expected, ambiguous):
    assert dates.parse_mdy_compact(raw) == expected
    assert dates.mdy_is_ambiguous(raw) is ambiguous


def test_fixed_formats():
    assert dates.parse_fixed("03051985", "DDMMYYYY") == date(1985, 5, 3)
    assert dates.parse_fixed("3051985", "DDMMYYYY") == date(1985, 5, 3)   # leading zero lost
    assert dates.parse_fixed("31021985", "DDMMYYYY") is None
    assert dates.parse_fixed("20101012", "YYYYMMDD") == date(2010, 10, 12)
    assert dates.parse_fixed("2010101", "YYYYMMDD") is None


def test_parse_any_routes_by_format():
    assert dates.parse_any("2022-05-11", "ISO") == date(2022, 5, 11)
    assert dates.parse_any("6/15/2022", "MDY_SLASH") == date(2022, 6, 15)
    assert dates.parse_any("6152022", "MDY_COMPACT") == date(2022, 6, 15)
    assert dates.parse_any("20101012", "YYYYMMDD") == date(2010, 10, 12)
