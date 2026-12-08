from datetime import date

from skypoints.redemptions import flatten, flatten_file
from skypoints.pipeline import severity_of


def test_sample_payload_flattens_to_two_rows():
    doc = {
        "member_id": "223457", "feed_date": "20240115",
        "redemptions": [
            {"txn_id": "RX10091", "txn_date": "20240110", "partner": "AeroLink", "miles_redeemed": 12000, "status": "COMPLETED"},
            {"txn_id": "RX10092", "txn_date": "20240113", "partner": "SkyPoints", "miles_redeemed": 5000, "status": "PENDING"},
        ],
    }
    good, bad = flatten(doc)
    assert bad == []
    assert [g["txn_id"] for g in good] == ["RX10091", "RX10092"]
    assert good[0]["txn_date"] == date(2024, 1, 10)
    assert good[0]["feed_date"] == date(2024, 1, 15)
    assert good[1]["miles_redeemed"] == 5000


def test_empty_array_gives_nothing():
    assert flatten({"member_id": "1", "feed_date": "20240115", "redemptions": []}) == ([], [])


def test_bad_rows_are_rejected_not_dropped():
    doc = {"member_id": "1", "feed_date": "20240115", "redemptions": [
        {"txn_id": "", "txn_date": "20240110", "miles_redeemed": 10},
        {"txn_id": "A", "txn_date": "20240110", "miles_redeemed": -5},
        {"txn_id": "B", "txn_date": "20241310", "miles_redeemed": 10},
        {"txn_id": "C", "txn_date": "20240110", "miles_redeemed": 10.5},
        {"txn_id": "D", "txn_date": "20240110", "miles_redeemed": "12000"},
    ]}
    good, bad = flatten(doc)
    assert [g["txn_id"] for g in good] == ["D"]
    reasons = [b["reject_reasons"] for b in bad]
    assert reasons == ["TXN_ID_MISSING", "MILES_INVALID", "TXN_DATE_INVALID", "MILES_INVALID"]


def test_missing_member_id_rejects_every_row():
    good, bad = flatten({"feed_date": "20240115", "redemptions": [{"txn_id": "A", "txn_date": "20240110", "miles_redeemed": 1}]})
    assert good == [] and "MEMBER_ID_MISSING" in bad[0]["reject_reasons"]


def test_day_two_file():
    results = list(flatten_file("data/SKYPOINTS_REDEMPTION_20240116.json"))
    good = [g for r in results for g in r[0]]
    bad = [b for r in results for b in r[1]]
    assert {g["txn_id"] for g in good} == {"RX10092", "RX10101"}
    assert len(bad) == 2


def test_check_severity_parsing():
    assert severity_of("-- severity: warn\nselect 1") == "warn"
    assert severity_of("-- severity: error\nselect 1") == "error"
    assert severity_of("select 1") == "error"
