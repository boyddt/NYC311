---
metric: time_to_close
owner: aristotle
status: draft
last_verified: 2026-10-19
source_columns: NYC311.Created_Date, NYC311.Closed_Date, NYC311.Status, NYC311.agency_id, NYC311.Problem
query: docs/queries/time_to_close.sql
---

# Time to close

## Definition

Time to close is the elapsed time from a service request's `Created_Date` to its
`Closed_Date`, in hours, summarised per agency and `Problem` for a cohort of
requests created in a chosen window. It describes only requests that have a
usable close time; it is never an average over all requests.

## Formula

In words: for requests created in the window, keep those with `Status = 'Closed'`
and a `Closed_Date` strictly after `Created_Date`, not in the future, and with a
non-midnight `Created_Date`. For the kept rows, take the difference in hours, then
report the median, the mean and the 90th percentile, with the count of kept rows.

Expression:

    TIMESTAMPDIFF(SECOND, Created_Date, Closed_Date) / 3600

Report the median first. Durations are strongly right-skewed, so the mean sits
well above the median for most groups and is a poor summary on its own. Always
publish the count of kept rows and the count of each exclusion next to the
statistic.

## Why computed this way

- **Cohort by creation date.** Grouping by `Created_Date` fixes the population.
  Grouping by close date would mix requests from different periods and make
  recent months look fast.
- **Hours, not days.** Police-handled categories close in about an hour, while
  housing categories take days to weeks. Hours keeps both readable; divide by 24
  for days.
- **Median and 90th percentile, not only the mean.** The tail is long and the
  mean is dominated by a few very slow requests.
- **Closed rows only, with the open share reported.** A closed-only statistic
  is survivorship-biased: requests still open are the slowest and are missing.
  The query returns the open count per group (`n_open_censored`) so the reader
  can judge the bias. Use windows of complete months that ended well before the
  feed's end.
- **Zero durations are excluded, not kept as fast.** They are administrative
  closes on receipt (see below), not operational speed.
- **Source errors are excluded and counted, never clamped.**

## Inclusions and exclusions

A row is included only if no exclusion below applies. The query labels each row
with the first reason that applies, so the reason counts sum to the cohort size.
Every check below is a query; run it from the project root with `db/q`.

### Included

Requests with `Status = 'Closed'`, `Closed_Date > Created_Date`,
`Closed_Date <= NOW()`, and a non-midnight `Created_Date`.

### Excluded: midnight `Created_Date` (`x_midnight_created`)

A midnight timestamp is a source data error, not a real 00:00:00 creation. The
time of day is lost, so the duration is unreliable.

    SELECT COUNT(*) FROM NYC311 WHERE TIME(Created_Date) = '00:00:00';

### Excluded: no `Closed_Date` (`open_no_closed_date`)

An open request has no close time. These rows are not errors; they are the
censored part of the cohort, and are reported as `n_open_censored`, not dropped
silently. Most rows with a NULL close time are not `Closed`, but a small number
of `Closed` rows also lack a date and fall here.

    SELECT Status, COUNT(*) FROM NYC311 WHERE Closed_Date IS NULL GROUP BY Status;

### Excluded: `Closed_Date` in the future (`x_closed_in_future`)

A few rows carry a close time later than today, for example a year 2033 value on
a 2022 request. Compare against `NOW()`, not against the maximum `Created_Date`:
the feed lags, and legitimate closes can be later than the newest creation.

    SELECT Unique_Key, agency_id, Created_Date, Closed_Date, Status
    FROM NYC311 WHERE Closed_Date > NOW();

### Excluded: `Closed_Date` before `Created_Date` (`x_closed_before_created`)

Source error. It includes placeholder close dates in 1899 and 1900 (a 1899-12-31
19:00:00 value looks like midnight 1900-01-01 shifted by a time zone offset;
that reading is inferred, not checked) and
2019 dates on 2020 requests. Most of the rest comes from one agency and
category: Department of Transportation, `Street Light Condition`, with close times
a day to several months before creation, in every year since 2020. Do not clamp
these to zero.

    SELECT a.agency_name, n.Problem, COUNT(*) n
    FROM NYC311 n JOIN agencies a USING (agency_id)
    WHERE n.Closed_Date < n.Created_Date
    GROUP BY a.agency_name, n.Problem ORDER BY n DESC LIMIT 10;

    SELECT Closed_Date, COUNT(*) FROM NYC311
    WHERE Closed_Date < '2000-01-01' GROUP BY Closed_Date;

### Excluded: zero duration (`x_zero_duration`)

`Closed_Date = Created_Date` to the second. Requests close on receipt and
carry the creation time as the close time, mainly Department of Transportation
street-light, street-condition and traffic-signal requests, and also Department of Environmental Protection, Department of Health and Mental
Hygiene, Department of Buildings and Department of Sanitation requests. This is
administrative, not a fast response. Positive durations of 60 seconds or less also occur, but
fewer than the exact zeros (checked 2026-10-19 across the whole table), and they cannot be told apart from a
quick real close, so they are not excluded.

    SELECT a.agency_name, COUNT(*) n
    FROM NYC311 n JOIN agencies a USING (agency_id)
    WHERE n.Closed_Date = n.Created_Date
    GROUP BY a.agency_name ORDER BY n DESC;

### Excluded: `Status` other than `Closed` (`x_status_not_closed`)

Some requests in `Assigned`, `In Progress`, `Open`, `Pending`, `Started` and
`Unspecified` carry a `Closed_Date`. The status says the case is still live, so
the date cannot be trusted as a final close. This is a small share of rows.

    SELECT Status, COUNT(*), COUNT(Closed_Date) FROM NYC311 GROUP BY Status;

## Edge cases and known limits

- **Right-censoring.** Recent cohorts are biased fast, because slow requests
  have not closed yet. Compare `n_open_censored` to `n_created`. Do not report a
  window that ends in the newest partial month as a trend.
- **Data currency.** Before any use over time, run the coverage check in
  CLAUDE.md, "Data currency". The newest month is partial and must be excluded or
  labelled.
- **Date-only close times.** Some agencies write `Closed_Date` at midnight, so the
  close has day resolution only (Department of Sanitation and Department of
  Buildings most of all). Hours-level statistics for those agencies are coarse and
  can read as an offset of up to a day. Check:
  `SELECT agency_id, COUNT(*) FROM NYC311 WHERE TIME(Closed_Date) = '00:00:00' GROUP BY agency_id;`
- **Near-instant closes.** Department of Health and Mental Hygiene, Department of
  Buildings, Department of Transportation and Department of Environmental
  Protection have large numbers of requests closed within 60 seconds of creation,
  nearly all of them exact zeros. For Department of Environmental Protection
  `Water System`, exact-zero rows are a large share of the cohort, so its
  statistics describe the non-instant remainder only; report `n_zero_duration`
  beside them. Check: count `TIMESTAMPDIFF(SECOND, Created_Date, Closed_Date)
  BETWEEN 0 AND 60` against `Closed_Date = Created_Date` per agency.
- **What "closed" means differs by agency.** A police close means the unit
  responded or found nothing; a housing close can mean the owner certified
  correction. The metric measures the record, not the fix. Do not rank agencies
  without saying this.
- **One count is one report.** `Problem` values are complaints, not conditions,
  and the same incident can produce several requests. Taxonomy changes over time:
  check distinct `Problem` values per year before comparing years.
- **Reopens.** The table holds one `Closed_Date` per request. A request closed and
  later reopened is not distinguishable here. [INSERT: not verified whether
  reopened requests overwrite the earlier close time.]
- **Lookup rows.** Group on `agency_id`, not the text. One agency row ("3-1-1")
  holds a single request with no close date.
- **Percentile method.** MariaDB has `PERCENTILE_CONT` only as a window function.
  The query computes it per row over each group, then collapses with `MAX`. It
  interpolates between the two middle values. For very large cohorts it is slow.

## Implementation

[docs/queries/time_to_close.sql](../queries/time_to_close.sql). Set the window at
the top, then run `db/q < docs/queries/time_to_close.sql`. Piping the file is
required: a first argument that begins with `--` is read as an option.

Core of the rule:

    CASE WHEN TIME(Created_Date) = '00:00:00' THEN 'x_midnight_created'
         WHEN Closed_Date IS NULL             THEN 'open_no_closed_date'
         WHEN Closed_Date > NOW()             THEN 'x_closed_in_future'
         WHEN Closed_Date < Created_Date      THEN 'x_closed_before_created'
         WHEN Closed_Date = Created_Date      THEN 'x_zero_duration'
         WHEN Status <> 'Closed'              THEN 'x_status_not_closed'
         ELSE 'valid' END

Verified 2026-10-19: the query ran on MariaDB 10.11 for the window 2025-01-01 to
2026-01-01 in about one minute. One group (NYPD, `Noise - Commercial`, June 2025)
was recomputed by hand from sorted rows and its median matched the query's
`PERCENTILE_CONT` output.

## Change log

- 2026-10-19: First version. Counts from the full table on this date (all
  `db/q`, table `NYC311`, 22,833,216 rows; feed end 2026-10-17; coverage check
  passed, months through 2026-09 between about 302 and 349 thousand rows,
  October partial):
  - NULL `Closed_Date`: 440,019 (of which `Status = 'Closed'`: 53,939).
  - `Closed_Date` before `Created_Date`: 47,296; of these 44,699 are Department of
    Transportation `Street Light Condition`.
  - Equal `Closed_Date` and `Created_Date`: 509,398.
  - Midnight `Created_Date`: 19,645.
  - `Closed_Date` after `NOW()`: 2 (one dated 2033-03-01).
  - Rows with a `Closed_Date` and `Status` other than `Closed`: 81,275.
