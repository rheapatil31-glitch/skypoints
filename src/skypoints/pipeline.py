"""Runs one business day through the warehouse.

    python -m skypoints.pipeline deploy
    python -m skypoints.pipeline run 2024-01-15
    python -m skypoints.pipeline lint data/SKYPOINTS_MEMBER_20240115.dat
    python -m skypoints.pipeline lint data/country/USA.csv --source USA

Connection settings come from SF_ACCOUNT, SF_USER, SF_PASSWORD, SF_WAREHOUSE
and optionally SF_ROLE.
"""
import argparse
import os
import re
import sys
from datetime import date, datetime
from pathlib import Path

from skypoints.preflight import business_date, lint_member_file
from skypoints.sources import SOURCES, lint_country_file

ROOT = Path(__file__).resolve().parents[2]
SQL_DIR = ROOT / "sql"


def connect():
    import snowflake.connector  # imported late so tests don't need it

    return snowflake.connector.connect(
        account=os.environ["SF_ACCOUNT"],
        user=os.environ["SF_USER"],
        password=os.environ["SF_PASSWORD"],
        warehouse=os.environ["SF_WAREHOUSE"],
        role=os.environ.get("SF_ROLE"),
        database="SKYPOINTS",
    )


def severity_of(sql: str) -> str:
    m = re.search(r"^--\s*severity:\s*(error|warn)", sql, re.IGNORECASE | re.MULTILINE)
    return m.group(1).lower() if m else "error"


def deploy(conn):
    for f in sorted(SQL_DIR.glob("[0-9][0-9]_*.sql")):
        print(f"deploying {f.name}")
        conn.execute_string(f.read_text())


COPY_FILES = (
    "copy_member_file.sql", "copy_aus.sql", "copy_usa.sql", "copy_ind.sql",
    "copy_redemption_file.sql",
)


def copy_into_raw(conn, day: date):
    """day is a validated date object, so formatting it into the COPY is safe.
    A feed with no file on the stage just loads zero rows."""
    for name in COPY_FILES:
        sql = ((SQL_DIR / "ingest" / name).read_text()
               .replace("<yyyymmdd>", day.strftime("%Y%m%d"))
               .replace("<business_date>", day.isoformat()))
        conn.cursor().execute(sql)


def run_checks(conn, day: date) -> bool:
    ok = True
    for f in sorted((SQL_DIR / "checks").glob("*.sql")):
        sql = f.read_text()
        cur = conn.cursor()
        cur.execute(sql, {"file_date": day})
        rows = cur.fetchall()
        sev = severity_of(sql)
        if rows:
            print(f"[{sev.upper():5}] {f.stem}: {len(rows)} row(s)")
            for r in rows[:5]:
                print("        ", r)
            ok = ok and sev != "error"
        else:
            print(f"[ok   ] {f.stem}")
    return ok


def run_day(conn, day: date) -> bool:
    copy_into_raw(conn, day)
    cur = conn.cursor()
    for call in ("stg.sp_load_member_stg", "tgt.sp_split_members", "stg.sp_load_redemption"):
        cur.execute(f"call {call}(%(d)s)", {"d": day})
        print(cur.fetchone()[0])
    return run_checks(conn, day)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="skypoints")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("deploy")
    r = sub.add_parser("run")
    r.add_argument("day", type=lambda s: datetime.strptime(s, "%Y-%m-%d").date())
    l = sub.add_parser("lint")
    l.add_argument("path")
    l.add_argument("--source", choices=sorted(SOURCES), help="country extract; omit for the pipe feed")
    args = ap.parse_args(argv)

    if args.cmd == "lint":
        if args.source:
            rep = lint_country_file(args.path, SOURCES[args.source])
        else:
            business_date(Path(args.path).name, "member")
            rep = lint_member_file(args.path)
        for n, msg in rep.issues:
            print(f"line {n}: {msg}")
        print(f"{rep.detail_rows} detail rows, {len(rep.issues)} issue(s)")
        return 0 if rep.ok else 1

    conn = connect()
    try:
        if args.cmd == "deploy":
            deploy(conn)
            return 0
        return 0 if run_day(conn, args.day) else 1
    finally:
        conn.close()


if __name__ == "__main__":
    sys.exit(main())
