"""What each member feed looks like. Keep in step with ref.source_system in
sql/01_ref.sql (tests/test_sources.py fails if the two drift)."""
import csv
from dataclasses import dataclass
from pathlib import Path

from skypoints import dates
from skypoints.preflight import LintReport

KNOWN_TIERS = {"GLD", "SLV", "PLT"}


@dataclass(frozen=True)
class Source:
    name: str
    country_code: str
    date_fmt: str
    dob_fmt: str
    columns: dict          # canonical name -> header used in the file


SOURCES = {
    "AUS": Source("AUS", "AUS", "ISO", "ISO", {
        "member_id": "Unique ID", "member_name": "Member Name", "tier_code": "Tier Type",
        "dob": "Date of Birth", "enrollment_date": "Date of Enrollment",
        "last_flight_date": "Date of Flight"}),
    "USA": Source("USA", "USA", "MDY_COMPACT", "MDY_COMPACT", {
        "member_id": "ID", "member_name": "Name", "tier_code": "TierCode",
        "enrollment_date": "EnrollmentDate", "last_flight_date": "FlightDate"}),
    "IND": Source("IND", "IND", "MDY_SLASH", "MDY_SLASH", {
        "member_id": "ID", "member_name": "Name", "dob": "DOB", "tier_code": "TierCode",
        "enrollment_date": "EnrollmentDate", "member_type": "Individual or Corporate",
        "last_flight_date": "Flight Date"}),
}


def read_rows(path: str, source: Source):
    """Yield (line_number, canonical dict). utf-8-sig strips the BOM Excel adds."""
    with open(path, encoding="utf-8-sig", newline="") as fh:
        reader = csv.DictReader(fh)
        missing = [h for h in source.columns.values() if h not in (reader.fieldnames or [])]
        if missing:
            raise ValueError(f"{path}: missing columns {missing}")
        for n, row in enumerate(reader, start=2):
            yield n, {canon: dates.clean(row.get(header)) for canon, header in source.columns.items()}


def lint_country_file(path: str, source: Source) -> LintReport:
    rep = LintReport()
    seen = {}
    try:
        rows = list(read_rows(path, source))
    except ValueError as exc:
        rep.issues.append((1, str(exc)))
        return rep

    for n, r in rows:
        rep.detail_rows += 1
        if not r["member_id"]:
            rep.issues.append((n, "member id is empty"))
        elif r["member_id"] in seen:
            rep.issues.append((n, f"member id {r['member_id']} repeats line {seen[r['member_id']]}"))
        else:
            seen[r["member_id"]] = n
        if not r["member_name"]:
            rep.issues.append((n, "member name is empty"))

        enrolled = dates.parse_any(r["enrollment_date"], source.date_fmt)
        if enrolled is None:
            rep.issues.append((n, f"enrollment date missing or not a real date: {r['enrollment_date']!r}"))
        for field, fmt in (("last_flight_date", source.date_fmt), ("dob", source.dob_fmt)):
            raw = r.get(field)
            if raw and dates.parse_any(raw, fmt) is None:
                rep.issues.append((n, f"{field} not a real date: {raw!r}"))

        if source.date_fmt == "MDY_COMPACT":
            for field in ("enrollment_date", "last_flight_date"):
                if dates.mdy_is_ambiguous(r.get(field)):
                    rep.issues.append((n, f"{field} can be read two ways: {r[field]!r}"))

        flown = dates.parse_any(r.get("last_flight_date"), source.date_fmt)
        if enrolled and flown and flown < enrolled:
            rep.issues.append((n, "last flight is before enrollment"))
        if r.get("tier_code") and r["tier_code"].upper() not in KNOWN_TIERS:
            rep.issues.append((n, f"unknown tier {r['tier_code']!r}"))
        if r.get("member_type") and r["member_type"].upper() not in ("I", "C"):
            rep.issues.append((n, f"unexpected member type {r['member_type']!r}"))
    return rep


def id_collisions(paths: dict[str, str]) -> dict[str, list[str]]:
    """member ids that show up in more than one country file, {id: [AUS, USA..]}"""
    seen: dict[str, list[str]] = {}
    for name, path in paths.items():
        for _, r in read_rows(path, SOURCES[name]):
            if r["member_id"]:
                seen.setdefault(r["member_id"], []).append(name)
    return {k: v for k, v in seen.items() if len(v) > 1}
