from pathlib import Path

import pytest

from skypoints.sources import SOURCES, id_collisions, lint_country_file, read_rows

DATA = Path("data/country")
FILES = {name: str(DATA / f"{name}.csv") for name in SOURCES}


def msgs(name):
    return [m for _, m in lint_country_file(FILES[name], SOURCES[name]).issues]


def test_ind_file_is_clean():
    rep = lint_country_file(FILES["IND"], SOURCES["IND"])
    assert rep.detail_rows == 3 and rep.ok


def test_aus_flags_the_impossible_enrollment_date_but_not_null_dob():
    issues = lint_country_file(FILES["AUS"], SOURCES["AUS"]).issues
    assert [n for n, _ in issues] == [3]                       # Jonnathan
    assert "2021-13-13" in issues[0][1]
    # Mike has DOB 'NULL' on line 2. optional field, so no issue


def test_usa_flags_ambiguous_dates_on_john_only():
    issues = lint_country_file(FILES["USA"], SOURCES["USA"]).issues
    assert {n for n, _ in issues} == {3}
    assert all("two ways" in m for _, m in issues)


def test_null_text_is_read_as_missing():
    rows = dict(read_rows(FILES["AUS"], SOURCES["AUS"]))
    assert rows[2]["dob"] is None
    assert rows[3]["dob"] == "1997-12-13"


def test_bom_does_not_end_up_in_the_first_header():
    rows = list(read_rows(FILES["USA"], SOURCES["USA"]))
    assert rows[0][1]["member_id"] == "1"


def test_ids_overlap_across_all_three_countries():
    clash = id_collisions(FILES)
    assert clash == {i: ["AUS", "USA", "IND"] for i in ("1", "2", "3")}


def test_wrong_columns_are_reported(tmp_path):
    bad = tmp_path / "USA.csv"
    bad.write_text("ID,Name\n1,Sam\n")
    rep = lint_country_file(str(bad), SOURCES["USA"])
    assert not rep.ok and "missing columns" in rep.issues[0][1]


@pytest.mark.parametrize("name", sorted(SOURCES))
def test_python_config_matches_sql_seed(name):
    """ref.source_system in sql/01_ref.sql must agree with SOURCES."""
    s = SOURCES[name]
    seed = Path("sql/01_ref.sql").read_text()
    expected = f"('{s.name}', '{s.country_code}', '{s.date_fmt}', '{s.dob_fmt}', 'COUNTRY')"
    assert expected in " ".join(seed.split()).replace("(  '", "('")
