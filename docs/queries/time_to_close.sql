-- time_to_close.sql
-- Metric note: docs/metrics/time_to_close.md
-- Run: db/q < docs/queries/time_to_close.sql   (from the project root; a leading "--" makes db/q treat an argument as an option, so pipe the file)
-- Database nyc311_calls, MariaDB 10.3 or later (window functions and
-- PERCENTILE_CONT are required; checked on 10.11).
--
-- What it returns: one row per agency and Problem for requests CREATED in the
-- window below. Time to close = Closed_Date minus Created_Date, in hours.
--
-- Change the window here. Use a window of complete months that ended well
-- before the feed's end: recent cohorts are right-censored (requests still open
-- have no Closed_Date), so their closed-only statistics read too fast.
-- Check the feed's end first: SELECT MAX(Created_Date) FROM NYC311;
SET @win_start = '2025-01-01';   -- inclusive
SET @win_end   = '2026-01-01';   -- exclusive
SET @min_n     = 30;             -- hide groups with fewer valid closed rows

WITH scoped AS (
    -- Every request created in the window, with one flag per exclusion rule.
    -- Flags are evaluated in the order of the CASE below; a row gets the first
    -- reason that applies, so the reason counts add up to the total.
    SELECT n.agency_id,
           n.Problem,
           TIMESTAMPDIFF(SECOND, n.Created_Date, n.Closed_Date) / 3600 AS hrs,
           CASE
               WHEN TIME(n.Created_Date) = '00:00:00'      THEN 'x_midnight_created'
               WHEN n.Closed_Date IS NULL                  THEN 'open_no_closed_date'
               WHEN n.Closed_Date > NOW()                  THEN 'x_closed_in_future'
               WHEN n.Closed_Date < n.Created_Date         THEN 'x_closed_before_created'
               WHEN n.Closed_Date = n.Created_Date         THEN 'x_zero_duration'
               WHEN n.Status <> 'Closed'                   THEN 'x_status_not_closed'
               ELSE 'valid'
           END AS reason
    FROM NYC311 n
    WHERE n.Created_Date >= @win_start
      AND n.Created_Date <  @win_end
),
pct AS (
    -- Percentiles per group over valid rows only. MariaDB computes
    -- PERCENTILE_CONT as a window function, not as an aggregate, so each valid
    -- row carries its group's value and the outer query collapses them.
    SELECT agency_id, Problem, hrs,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY hrs)
               OVER (PARTITION BY agency_id, Problem) AS median_hrs,
           PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY hrs)
               OVER (PARTITION BY agency_id, Problem) AS p90_hrs
    FROM scoped
    WHERE reason = 'valid'
),
stats AS (
    SELECT agency_id, Problem,
           COUNT(*)               AS n_valid,
           MAX(median_hrs)        AS median_hrs,
           AVG(hrs)               AS mean_hrs,
           MAX(p90_hrs)           AS p90_hrs
    FROM pct
    GROUP BY agency_id, Problem
),
counts AS (
    SELECT agency_id, Problem,
           COUNT(*)                                   AS n_created,
           SUM(reason = 'open_no_closed_date')        AS n_open_censored,
           SUM(reason = 'x_zero_duration')            AS n_zero_duration,
           SUM(reason = 'x_closed_before_created')    AS n_closed_before_created,
           SUM(reason = 'x_closed_in_future')         AS n_closed_in_future,
           SUM(reason = 'x_midnight_created')         AS n_midnight_created,
           SUM(reason = 'x_status_not_closed')        AS n_status_not_closed
    FROM scoped
    GROUP BY agency_id, Problem
)
SELECT a.agency_name,
       c.Problem,
       c.n_created,
       s.n_valid,
       ROUND(s.median_hrs, 1) AS median_hrs,
       ROUND(s.mean_hrs, 1)   AS mean_hrs,
       ROUND(s.p90_hrs, 1)    AS p90_hrs,
       c.n_open_censored,
       c.n_zero_duration,
       c.n_closed_before_created,
       c.n_closed_in_future,
       c.n_midnight_created,
       c.n_status_not_closed
FROM counts c
JOIN stats s    ON s.agency_id = c.agency_id AND s.Problem <=> c.Problem
JOIN agencies a ON a.agency_id = c.agency_id
WHERE s.n_valid >= @min_n
ORDER BY c.n_created DESC
LIMIT 50;
