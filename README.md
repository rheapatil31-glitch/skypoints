# SkyPoints member and redemption pipeline

Loads SkyPoints member data and partner redemption transactions into Snowflake,
splits members into one table per country, and flattens the redemption JSON so
it can be joined back to members.

Inputs we handle:

| Feed | Format | Country comes from | Member id is |
|---|---|---|---|
| `PROFILE_FEED` (the daily pipe file in the brief) | `\|D\|Elena\|223457\|...` | a column in the row | unique program-wide |
| `AUS` | csv, ISO dates (`2022-05-11`) | the file | only unique inside the file |
| `USA` | csv, dates like `6152022` | the file | only unique inside the file |
| `IND` | csv, dates like `6/15/2022` | the file | only unique inside the file |
| Redemptions | json, one document per member per day | n/a | program-wide |

## Flow

```
pipe file --\
AUS.csv ----+--> raw.member_profile_raw --> stg.member_stg --> tgt.table_<country> (x N)
USA.csv ----+      (all varchar)            stg.member_reject    + tgt.member_country_xref
IND.csv ---/
redemption json -> raw.redemption_raw ----> tgt.member_redemption
                                            stg.redemption_reject
                                                      \                 /
                                                   mart.v_redemption_enriched
```

Each feed has a row in `ref.source_system` saying how to read its dates and
whether its ids are global. Adding a feed is a config row, a COPY statement and
an entry in `src/skypoints/sources.py`.

| Deliverable | Where |
|---|---|
| 1. DDL (raw, staging, country tables) | `sql/00` to `sql/03`, `sql/06` |
| 2. Staging load with Age and Stale_Member | `sql/04_load_staging.sql` |
| 3. Split by country, latest record wins | `sql/05_split_countries.sql` |
| 4. JSON flatten and join back to members | `sql/06_redemptions.sql`, `sql/07_views.sql`, "Joining redemptions" below |
| 5. Validations | reject and warning logic in `04`/`06`, `sql/checks/*.sql`, `src/skypoints/preflight.py`, `sources.py` |

## Tools

Snowflake (SQL and Snowflake Scripting), Python 3.10+, `snowflake-connector-python`,
pytest, Git. No other services.

## Running it

```
pip install -r requirements.txt
pytest                                   # no Snowflake needed

PYTHONPATH=src python -m skypoints.pipeline lint data/country/AUS.csv --source AUS
PYTHONPATH=src python -m skypoints.pipeline lint data/SKYPOINTS_MEMBER_20240116.dat

export SF_ACCOUNT=... SF_USER=... SF_PASSWORD=... SF_WAREHOUSE=...
PYTHONPATH=src python -m skypoints.pipeline deploy
# put data/country/*.csv on @raw.stg_country_files and the .dat/.json files on
# @raw.stg_member_files / @raw.stg_redemption_files
PYTHONPATH=src python -m skypoints.pipeline run 2022-09-01   # the three country extracts
PYTHONPATH=src python -m skypoints.pipeline run 2024-01-15   # pipe feed + redemptions, day 1
PYTHONPATH=src python -m skypoints.pipeline run 2024-01-16   # Ravi moves IND -> CAN
```

The country extracts have no date in their name, so the business date you pass
to `run` is what they are stamped with. `2022-09-01` gives a useful mix of stale
and active members. No Snowflake? Everything in the Python half runs offline.

## What the three country files showed

| Finding | Handling |
|---|---|
| **Ids 1, 2, 3 appear in all three files for different people** | A member is identified by `member_key`: the id for the pipe feed, `COUNTRY-id` for the extracts. Without this AUS 1 (Mike) and USA 1 (Sam) would be one member who "moved". Check 14 reports reused ids. |
| Three different layouts and column names (`Unique ID` / `ID`, `Tier Type` / `TierCode`...) | One landing table, one COPY per feed mapping its columns by position. |
| Three date formats | `ref.source_system.date_fmt`, read by `stg.parse_any_date`. |
| AUS `Jonnathan` enrolled `2021-13-13` | Not a real date. Enrollment is mandatory, so the row is rejected, with the original value kept. |
| AUS `Mike` DOB is the text `NULL` | Treated as missing (`stg.clean_str`). DOB is optional, so he loads with a null age. |
| USA dates have no padding. `1052022` is 5 Jan or 10 May, `1152022` is 15 Jan or 5 Nov | Read as month-first-digit when that gives a real date, and tagged `DATE_AMBIGUOUS`. The right fix is the source sending padded or ISO dates. |
| IND `8/13/1982` | Only readable month-first, and nothing else in the file contradicts that, so slash dates are M/D/YYYY. This is an assumption. |
| IND has `Individual or Corporate` (I or C), the others do not | Kept as `member_type`; anything else gets a warning. |
| USA has no DOB, AUS and IND do | DOB is optional, so Age is null for USA. |
| Files start with a UTF-8 BOM and use CRLF | BOM sits in the skipped header line in Snowflake, and is stripped in Python. |
| Country is not a column in these files | Taken from the feed, not guessed from the row. |

## What the pipe feed sample showed

| Observation | Handling |
|---|---|
| Spec lists 11 fields (with Post Code), header and sample have 10 | Follow the header. Post_Code is nullable in stg and tgt. Extra fields are rejected via `overflow`. |
| Country codes mix ISO3 (`USA`, `IND`) with others (`PHIL`, `AU`) | `ref.country_alias` maps to ISO3. Unknown codes are rejected and reported by check 07. |
| DOB `03051985` is ambiguous, and staging shows `3051985` (zero lost in a numeric cast) | Land as varchar, left-pad to 8, parse as DDMMYYYY. Assumption. |
| Spec marks Member Name as the key, Member ID as not | Treated as swapped. Names are not unique. Worth confirming. |
| Staging sample says `County` and has no Agent_Name for 4 of 5 rows | Named `country_*` throughout. Agent is optional per spec. |
| Redemption `PENDING` then `COMPLETED` for the same txn | `tgt.member_redemption` keeps the newest status per txn_id. |

## Decisions worth knowing about

**Latest record wins.** Order is newest file date, then newest `last_flight_date`,
then later row in the file. The source sends no update timestamp, so this is the
best signal available. It also holds across days: `member_country_xref`
remembers which file last set a member's country, and an older file arriving late
is ignored. When a member moves, they are deleted from the old country table
before the merge into the new one, so a member lives in exactly one table.

**Country moves can only be seen in the pipe feed.** The three extracts have
country-scoped ids, so nothing says AUS 1 and India 1 are the same person. If a
person did move between those countries we would see two members. Getting a
program-wide id into those extracts is the real fix, and the first thing I would
ask the source for.

**Everything is set-based SQL.** Python never touches rows at volume. It checks
files, calls the procedures and runs the checks. The country merges are generated
from `ref.country`, so a new country is one insert plus
`call tgt.sp_ensure_country_tables()`.

**Reject, warn, or pass.** A missing mandatory field, an impossible date in a
mandatory column, an unroutable country, or extra fields send the row to a reject
table with the original values and a reason, so a fixed row can be replayed.
Softer problems load but are tagged in `dq_warnings`. A day's raw row count must
equal staged plus rejected or the procedure fails, which also catches a feed
missing from `ref.source_system`.

**Age and Stale_Member are as of the file date**, not `current_date`, so reruns of
an old day give the same answer. Stale means no flight in more than 90 days, or
no flight at all. Persisted age goes out of date; use `dob` when you need it today.

**Reruns are safe.** Staging and redemption procedures clear their own day first,
and merges are keyed.

## Joining redemptions to members

Redemptions carry only `member_id`; the profile lives in one of N country tables.
`tgt.member_country_xref` says which one and `tgt.v_member_all` is the union of
all country tables, rebuilt from `ref.country`.
`mart.v_redemption_enriched` left-joins both, because a redemption can arrive
before its profile does.

Two things to know. First, the join is `member_key = member_id`, so it works for
members from the pipe feed and deliberately does not match members from the
country extracts: an id like `1` could be any of three people. Second, for a
single-country analysis, join the country table directly. The union is fine for
global reporting; if it becomes a bottleneck, a thin current-member dimension is
the next step. Anything computing a miles balance should filter on
`status = 'COMPLETED'`.

## Assumptions to confirm

- Pipe-feed file names are `SKYPOINTS_MEMBER_YYYYMMDD.dat` and
  `SKYPOINTS_REDEMPTION_YYYYMMDD.json`. The country files are matched as
  `AUS.csv`, `USA.csv`, `IND.csv`.
- DOB in the pipe feed is DDMMYYYY. Slash dates in the India file are M/D/YYYY.
- `Is_Active` is `A` or `I`. Tiers are GLD, SLV, PLT.
- Redemption statuses: COMPLETED, PENDING, CANCELLED, FAILED. Others are warnings.
- A day with more than 1% rejected rows fails check 08. That number is a guess.

## Scale

For billions of rows a day: ask the source for files of roughly 100 to 250 MB
compressed so COPY parallelises, or use Snowpipe on the bucket. Raw is append-only
and all parsing happens in one pass. The split only touches members present in
that day's file and the xref avoids scanning every country table. Cluster the
country tables on `member_key` if merges get slow, but measure first.
`member_redemption` is clustered on `txn_date` because queries are date ranged.

## Not done

- No orchestration (Airflow, Snowflake Tasks); the pipeline module is one call per day.
- No history of profile changes (SCD2). Country tables hold current state; raw is kept so history can be rebuilt.
- The SQL has not been run against a live Snowflake account by the author of this draft. The Python (date rules, linting, config drift) is unit tested; the SQL rules are mirrored in `dates.py` so the logic is covered, but the procedures themselves need a first run.
- The `.xlsx` original of the Australian file was supplied as csv.
