# Decisions

Newest first. One entry per choice: the date, what was decided, why, and what was
rejected.

## 2026-10-19: Time to close counts only clean, positive, closed durations

Defined in `docs/metrics/time_to_close.md`. Requests count only when `Status` is
Closed and `Closed_Date` is after `Created_Date`, not in the future, with a
non-midnight `Created_Date`. Source errors and zero-duration administrative closes
are excluded and reported per group, never clamped. Median leads, with p90, because
durations are right-skewed. Status stays `draft` until the open question on reopened
requests is checked.

## 2026-10-19: Documentation lives in Markdown under docs/

Business logic, calculations and code references are kept as Markdown in git, with
the runnable code in `docs/queries/`. Chosen because the files diff, review and
version with the code, stay readable to agents, and fit rule 1.8 for system files.
Rejected: a database table (no diffs, hidden from the repo), JSON as the primary
format (poor for explanation), and `.docx` as a source (does not diff; used only as
an output). A JSON or YAML metric registry is deferred until there are enough
metrics to need automated drift checks.
