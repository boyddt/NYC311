# Nightly load failures, 2026-10-13, 2026-10-14 and 2026-10-16

Written 2026-10-17 by Democritus. Read-only investigation: nothing in the loader,
database or watermark was changed. Source: `output/plato/nyc311_daily_2026-10.log`
(times are local, UTC-6), `output/plato/sweep_2026-10-16.log`, and read-only
queries run 2026-10-17.

## Summary

All three failures were Socrata feed faults on `:updated_at` queries, caught by the
loader's own guards. None was a loader bug, a database error, a lock clash or a
suspend. Each retry fired exactly 7,200 s after the last, so the machine stayed awake.
No watermark was advanced past unread rows. Row counts are healed; whether every
modified old record was re-read in two of the groups is not proven.

## The three nights

A "night ending 2026-10-13" is the run that started 2026-10-12 21:00 and finished
01:14 on the 13th. Each night made 3 attempts, 2 h apart.

| Night (ends) | Error (all 3 attempts) | Evidence |
|---|---|---|
| 2026-10-13 | Tie group drain came back short. Attempt 1 drained 12,667 rows of a group proven to hold at least 50,000; attempt 2 drained 39; attempt 3 drained 0. | Log, ending at line 1490. Guard raised `EtlError`, exit 1. |
| 2026-10-14 | Empty page at the cursor (2026-10-14 01:33:32) while an unfiltered probe showed rows at 2026-10-14 01:43:42. Same on all 3 attempts. | Log, ending at line 1531. Probe answers disagreed between replicas (some returned the day-stale 2026-10-13 01:38:33). |
| 2026-10-16 | Tie group drain came back short again: 38, 3,516 and 38 rows against at least 50,000. | Log, ending at line 1752. |

HTTP 503 and 500 responses (retried by the loader) appear on the 13th, 15th and 16th,
a sign the endpoint was unhealthy. The 2026-10-04 night failed the same way (drained
0 rows, log line 524) and later healed, so this is recurring, not new.

## Cause

This is the fault CLAUDE.md describes under "The silent drain" and "The empty page":
the feed returns truncated or empty answers to filters on `:updated_at`, while the
unfiltered newest-row probe is correct. The drain guard and the empty-page probe
turned what used to be silent data loss into a loud non-zero exit. The failures are
the guards working. I checked and ruled out:

- Lock: no "already running" (exit 3) lines; each attempt started on schedule.
- Suspend or kill: no gaps beyond the 7,200 s waits, no exit 143 or 130.
- DB: every commit succeeded; no SQL errors in the log.
- Loader: errors are the deliberate `EtlError` guards, not exceptions.

## Did later runs heal them

Mostly yes, by count.

- 2026-10-14 21:00 run: succeeded on attempt 2 (23:27). It drained the 2026-10-15
  01:33:20 group (527,146 rows at that stamp), advanced the watermark, and reconcile
  reported DB shortfall 0.
- 2026-10-16, around 14:13 (manual, `sweep_2026-10-16.log`): `created_date` sweep of
  9 windows, 2026-10-08 to 2026-10-16, 73,285 rows. Not part of the cron path.
- 2026-10-16 21:00 run: succeeded on attempt 1, drained 527,970 rows, watermark
  2026-10-16 02:20:02.119, reconcile shortfall 0 (22,811,427 API vs 22,811,435 DB,
  +8 DB extra, the known withdrawn requests).
- Database read 2026-10-17: `etl_watermark` = 2026-10-16 02:20:02.119;
  `etl_sweep_progress` 266 windows, 2026-01-01 to 2026-10-16. Created-date counts
  for 2026-10-08 to 2026-10-14 match the sweep log exactly.

Not proven: reconcile compares counts by `created_date`, so it cannot see a stale
copy of an old record whose `:updated_at` change sat in an unread tie group. The
2026-10-13 01:33:12 and 2026-10-14 01:33:32 groups were stepped past with only about
73,000 to 80,000 rows visible, against 500,000+ on the nights that drained fully.
Whether those groups were small or truncated I could not determine from the log. I
did not check this against the API and did not launch a repair, consistent with the
training-database guidance (report, do not run a repair campaign).

## Suggested follow-ups (not done)

- If freshness of old records matters, a `--resweep` of `created_date` windows
  cannot find them either; only a full-feed comparison would. Decide whether that is
  worth the cost.
- Failures cluster on nights with 500K-row re-stamps and 503s. The retry window
  (2 h spacing, 3 attempts) did not outlast the fault on three nights; a later third
  attempt may help, but that is a Thales/Plato decision.
