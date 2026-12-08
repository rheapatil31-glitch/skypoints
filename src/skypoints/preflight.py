"""Cheap checks on a landed file, before any warehouse credits get spent on it.

This only looks at the shape of the file (name, header, field counts, mandatory
columns). The real validation at volume happens in SQL; this is the fast
feedback loop and what we run against the sample during a demo.
"""
import re
from dataclasses import dataclass, field
from datetime import date, datetime

EXPECTED_HEADER = [
    "Member_Name", "Member_Id", "Enrollment_Date", "Last_Flight_Date",
    "Tier_Code", "Agent_Name", "State", "Country", "DOB", "Is_Active",
]

_FILE_NAMES = {
    "member": re.compile(r"^SKYPOINTS_MEMBER_(\d{8})\.dat(\.gz)?$"),
    "redemption": re.compile(r"^SKYPOINTS_REDEMPTION_(\d{8})\.json(\.gz)?$"),
}


def business_date(filename: str, kind: str) -> date:
    m = _FILE_NAMES[kind].match(filename)
    if not m:
        raise ValueError(f"unexpected {kind} file name: {filename}")
    return datetime.strptime(m.group(1), "%Y%m%d").date()


def split_record(line: str) -> list[str]:
    # records start with a pipe, so the first element is always empty
    return line.rstrip("\r\n").split("|")[1:]


def check_header(line: str) -> list[str]:
    parts = split_record(line)
    if not parts or parts[0] != "H":
        return ["first line is not a header record"]
    cols = parts[1:]
    problems = []
    if len(cols) != len(EXPECTED_HEADER):
        problems.append(f"header has {len(cols)} columns, expected {len(EXPECTED_HEADER)}")
    for i, (got, want) in enumerate(zip(cols, EXPECTED_HEADER), start=1):
        if got.lower() != want.lower():
            problems.append(f"header column {i} is {got!r}, expected {want!r}")
    return problems


def _is_date(value: str, fmt: str = "%Y%m%d") -> bool:
    if len(value) != 8 or not value.isdigit():
        return False
    try:
        datetime.strptime(value, fmt)
        return True
    except ValueError:
        return False


@dataclass
class LintReport:
    detail_rows: int = 0
    issues: list = field(default_factory=list)  # (line_number, message)

    @property
    def ok(self) -> bool:
        return not self.issues


def lint_member_file(path: str, max_issues: int = 100) -> LintReport:
    rep = LintReport()

    def flag(n, msg):
        if len(rep.issues) < max_issues:
            rep.issues.append((n, msg))

    with open(path, encoding="utf-8") as fh:
        for p in check_header(fh.readline()):
            flag(1, p)

        for n, line in enumerate(fh, start=2):
            if not line.strip():
                continue
            parts = split_record(line)
            if parts[0] != "D":
                flag(n, f"unexpected record type {parts[0]!r}")
                continue
            rep.detail_rows += 1
            fields = parts[1:]
            if len(fields) != len(EXPECTED_HEADER):
                flag(n, f"{len(fields)} fields, expected {len(EXPECTED_HEADER)}")
                continue

            name, mid, enrolled, flown, _tier, _agent, _state, country, dob, active = fields
            if not name.strip():
                flag(n, "member name is empty")
            if not mid.strip():
                flag(n, "member id is empty")
            elif len(mid) > 18:
                flag(n, f"member id longer than 18 chars: {mid!r}")
            if not _is_date(enrolled):
                flag(n, f"enrollment date not YYYYMMDD: {enrolled!r}")
            if flown and not _is_date(flown):
                flag(n, f"last flight date not YYYYMMDD: {flown!r}")
            if dob and not _is_date(dob.zfill(8), "%d%m%Y"):
                flag(n, f"dob not DDMMYYYY: {dob!r}")
            if len(country) > 5:
                flag(n, f"country longer than 5 chars: {country!r}")
            if active and active not in ("A", "I"):
                flag(n, f"unexpected active flag {active!r}")
    return rep
