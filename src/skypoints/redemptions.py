"""Python version of the redemption flatten.

The warehouse does this with LATERAL FLATTEN (sql/06_redemptions.sql). This
exists to pin down the expected behaviour in tests and to replay a small file
locally. Do not use it for the real volume.
"""
import json
from datetime import date, datetime
from typing import Iterator


def _parse_date(value) -> date | None:
    if not isinstance(value, str) or len(value) != 8 or not value.isdigit():
        return None
    try:
        return datetime.strptime(value, "%Y%m%d").date()
    except ValueError:
        return None


def _as_miles(value) -> int | None:
    if isinstance(value, bool):
        return None
    try:
        num = float(value)
    except (TypeError, ValueError):
        return None
    if num <= 0 or not num.is_integer():
        return None
    return int(num)


def flatten(payload: dict) -> tuple[list[dict], list[dict]]:
    """One member document in, (good rows, rejected rows) out."""
    member_id = str(payload.get("member_id") or "").strip()
    feed_date = _parse_date(payload.get("feed_date"))
    good, bad = [], []

    for txn in payload.get("redemptions") or []:
        txn_id = str(txn.get("txn_id") or "").strip()
        txn_date = _parse_date(txn.get("txn_date"))
        miles = _as_miles(txn.get("miles_redeemed"))

        reasons = []
        if not txn_id:
            reasons.append("TXN_ID_MISSING")
        if not member_id:
            reasons.append("MEMBER_ID_MISSING")
        if txn_date is None:
            reasons.append("TXN_DATE_INVALID")
        if miles is None:
            reasons.append("MILES_INVALID")

        if reasons:
            bad.append({"reject_reasons": ",".join(reasons), "member_id": member_id, "txn": txn})
            continue

        good.append({
            "txn_id": txn_id,
            "member_id": member_id,
            "txn_date": txn_date,
            "partner": (txn.get("partner") or "").strip() or None,
            "miles_redeemed": miles,
            "status": (txn.get("status") or "").strip().upper() or None,
            "feed_date": feed_date,
        })
    return good, bad


def flatten_file(path: str) -> Iterator[tuple[list[dict], list[dict]]]:
    """ndjson, or a single json array, one document per member."""
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    stripped = text.lstrip()
    docs = json.loads(text) if stripped.startswith("[") else (
        json.loads(line) for line in text.splitlines() if line.strip()
    )
    for doc in docs:
        yield flatten(doc)
