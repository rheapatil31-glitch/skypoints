"""Date readers for the feeds we get.

These mirror the SQL functions in sql/02_raw_and_staging.sql one for one. The
SQL is what runs in the warehouse; this copy exists so the rules can be tested
without one. If you change a rule, change both (tests/test_dates.py pins the
values we have actually seen).
"""
import re
from datetime import date

_NULLS = {"", "NULL", "N/A"}


def clean(value: str | None) -> str | None:
    if value is None:
        return None
    v = value.strip()
    return None if v.upper() in _NULLS else v


def _make(y: str, m: str, d: str) -> date | None:
    try:
        return date(int(y), int(m), int(d))
    except ValueError:
        return None


def parse_iso(s: str | None) -> date | None:
    if s and re.fullmatch(r"\d{4}-\d{2}-\d{2}", s.strip()):
        y, m, d = s.strip().split("-")
        return _make(y, m, d)
    return None


def parse_mdy_slash(s: str | None) -> date | None:
    if s and re.fullmatch(r"\d{1,2}/\d{1,2}/\d{4}", s.strip()):
        m, d, y = s.strip().split("/")
        return _make(y, m, d)
    return None


def _cand_a(s: str) -> date | None:      # M + DD
    return _make(s[-4:], s[0], s[1:3]) if re.fullmatch(r"\d{7}", s) else None


def _cand_b(s: str) -> date | None:      # MM + D
    return _make(s[-4:], s[0:2], s[2]) if re.fullmatch(r"\d{7}", s) else None


def parse_mdy_compact(s: str | None) -> date | None:
    if not s:
        return None
    s = s.strip()
    if re.fullmatch(r"\d{6}", s):
        return _make(s[-4:], s[0], s[1])
    if re.fullmatch(r"\d{7}", s):
        return _cand_a(s) or _cand_b(s)
    if re.fullmatch(r"\d{8}", s):
        return _make(s[-4:], s[0:2], s[2:4])
    return None


def mdy_is_ambiguous(s: str | None) -> bool:
    if not s:
        return False
    s = s.strip()
    return _cand_a(s) is not None and _cand_b(s) is not None


def parse_fixed(s: str | None, fmt: str) -> date | None:
    """YYYYMMDD or DDMMYYYY. DDMMYYYY gets its leading zero back first."""
    if not s:
        return None
    s = s.strip()
    if fmt == "DDMMYYYY":
        s = s.zfill(8)
        return _make(s[4:], s[2:4], s[0:2]) if re.fullmatch(r"\d{8}", s) else None
    if fmt == "YYYYMMDD":
        return _make(s[:4], s[4:6], s[6:]) if re.fullmatch(r"\d{8}", s) else None
    raise ValueError(f"unknown fixed format {fmt}")


def parse_any(s: str | None, fmt: str) -> date | None:
    if fmt == "ISO":
        return parse_iso(s)
    if fmt == "MDY_SLASH":
        return parse_mdy_slash(s)
    if fmt == "MDY_COMPACT":
        return parse_mdy_compact(s)
    return parse_fixed(s, fmt)
