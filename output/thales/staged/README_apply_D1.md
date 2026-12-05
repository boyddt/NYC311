# Staged fix D1: reconcile_counts.py monthly window

Status: staged 2026-11-19, not applied, not tested against the database or the API.

## What changed

`output/thales/reconcile_counts.py` hardcoded the default monthly pass as
`("month", "2026-01-01", "2026-10-01")`. The nightly guard therefore had no
month-level view from October 2026 onward. The staged copy adds a pure function,
`default_month_window(today: date) -> tuple[str, str]`, and `main()` calls it with
`date.today()`.

- low: January 1 of the current year.
- high: first day of the month after the current month. December rolls over to
  January 1 of the next year.
- Semantics are unchanged: `api_counts` and `db_counts` both apply
  `>= low` and `< high`, so low is inclusive and high is exclusive. Run on any day
  in September 2026, the function returns the old hardcoded pair.
- Also changed: one import (`date`) and one usage line in the module docstring.
- Not changed: report format, exit codes, the final `total DB shortfall across
  periods` line the wrapper parses.

Files in this folder:

- `reconcile_counts.py`: full patched copy.
- `reconcile_counts_d1_month_range.patch`: unified diff against the live file
  (paths are `a/output/thales/reconcile_counts.py`, apply with `-p1` from the
  project root).
- `test_default_month_window.py`: seven unit tests of the pure function.

## Behaviour to know before applying

1. **The current month is now in the monthly pass.** The old window ended before
   the then-current month. Rows created after the nightly load but before the
   reconcile call could show as "DB short" for the current month. The year pass
   already includes the current year, so this exposure exists today; the monthly
   pass adds no new kind of risk, but it adds a second place to see it.
2. **Shortfall is counted twice.** `main()` sums the shortfall over the year pass
   and the monthly pass. A genuine gap in the current year already appeared in
   both passes for January to September. After this change a gap in October or
   later also appears in both, so a true shortfall of 600 rows reads as 1,200 and
   exceeds the wrapper's `SHORTFALL_TOLERANCE=1000`. This is existing behaviour
   extended to new months, not new logic. If the Owner wants it removed, that is a
   separate change (count only the monthly pass, or only the year pass).
3. **Early January.** On 1 January the window is that month alone (January 1 to
   February 1), and last year's months leave the monthly view. The year pass still
   covers last year in total. A late-December gap in the old year would show only
   at year level.
4. **Date source.** `date.today()` uses the machine's local date. Near midnight
   the window can differ by one month for a few hours at a month boundary; the
   effect is a view that includes or omits the new month's first rows, which is
   harmless.

## Pre-apply check (Ubuntu machine)

Do not apply while a nightly run is in progress. The run starts at 21:00 and
may retry at about 2 h intervals while holding the lock.

    cd ~/Dropbox/Agentics/NYC311
    flock -n /tmp/nyc311_daily_update.lock -c 'echo lock free' || echo "run in progress, stop"
    pgrep -af 'nyc311_daily_update|nyc311_etl|reconcile_counts' || echo "no related process"
    ls output/plato/nyc311_daily_FAILED 2>/dev/null && echo "latest night is unresolved"

Apply only when the first command prints `lock free` and the second prints
`no related process`. Prefer a daytime window well away from 21:00. If the
FAILED marker exists, tell the Owner before continuing; it does not block this fix.

## Capture a baseline first

Run the unpatched script and keep the output:

    set -a; . ~/.nyc311.env; set +a
    python output/thales/reconcile_counts.py > /tmp/reconcile_before.txt 2>&1
    grep -n 'By month\|total DB shortfall' /tmp/reconcile_before.txt

Use the project venv python named in `CLAUDE.md`. Note the line `By month, 2026-01-01
to 2026-10-01` and the shortfall figure.

## Apply

    cd ~/Dropbox/Agentics/NYC311
    cp output/thales/reconcile_counts.py /tmp/reconcile_counts.py.bak
    patch -p1 --dry-run < output/thales/staged/reconcile_counts_d1_month_range.patch
    patch -p1 < output/thales/staged/reconcile_counts_d1_month_range.patch
    python -m py_compile output/thales/reconcile_counts.py
    (cd output/thales/staged && python -m unittest test_default_month_window -v)

If the dry run reports a failed hunk, the live file has changed since staging.
Stop and ask Thales to re-stage against the current file. The patch was made
against a file with SHA-256
`ca055c94dd17ec638234a12bca181d2bab6b61c9983cb8bab221d6c7b0f8824b`; check with
`sha256sum output/thales/reconcile_counts.py` before applying.

Copying the staged file over the live one (`cp output/thales/staged/reconcile_counts.py
output/thales/reconcile_counts.py`) gives the same result when the hash matches.

## Verify

    python output/thales/reconcile_counts.py > /tmp/reconcile_after.txt 2>&1
    echo "exit: $?"
    grep -n 'By month\|total DB shortfall' /tmp/reconcile_after.txt
    diff <(sed -n '/^By year/,/^By month/p' /tmp/reconcile_before.txt) \
         <(sed -n '/^By year/,/^By month/p' /tmp/reconcile_after.txt)

Expected:

- Exit code 0.
- The month heading reads `By month, <this year>-01-01 to <first of next month>`.
  On 2026-11-19 that is `2026-01-01 to 2026-12-01`.
- Rows for 2026-01 through 2026-09 match the baseline apart from small live drift.
- New rows for 2026-10 and the current month appear. October should be near
  300 to 345 K rows on both sides (see Data currency in `CLAUDE.md`); the current
  month is partial.
- The last line still reads `checked at ...; total DB shortfall across periods: N`,
  which the wrapper's `sed` parses. Confirm the figure is under 1,000, remembering
  note 2 above.

Then run the wrapper's parse by hand:

    sed -n 's/.*total DB shortfall across periods: *\(-\{0,1\}[0-9,]*\).*/\1/p' /tmp/reconcile_after.txt

It must print one number. Do not run the wrapper itself to test; it runs the
loader too.

## Roll back

    cp /tmp/reconcile_counts.py.bak output/thales/reconcile_counts.py
    sha256sum output/thales/reconcile_counts.py

The hash should read `ca055c94dd17ec638234a12bca181d2bab6b61c9983cb8bab221d6c7b0f8824b`.
If `/tmp` was cleared, run `patch -R -p1 < output/thales/staged/reconcile_counts_d1_month_range.patch`
from the project root, or `git checkout output/thales/reconcile_counts.py` only if
the Owner confirms the committed version is the one wanted (the working copy has
uncommitted changes in this repository).

## What was and was not verified

Run on 2026-11-19 on the Windows-mounted copy, Python 3.12.3:

- Seven unit tests of `default_month_window` pass, with a stand-in for `pymysql`.
- The patch applies cleanly to the live file and reproduces the staged copy
  byte for byte.
- The staged file parses.

Not run: anything against the API or MariaDB, the `ruff` linter (not installed
here), and the nightly wrapper.
