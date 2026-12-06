# NYC 311 database notes

Moved 2026-12-05 from the team's agent definitions. Not re-verified on that date.

For anyone changing the schema, loading data or tuning queries. "CLAUDE.md" below
means this project's `CLAUDE.md`.

## Connection and tables

Connect through `db/q` from the project root, which reads `~/.my.cnf`. The account
has full DDL and DROP rights on a table of tens of millions of rows.

Database `nyc311_calls`:

- `NYC311`: InnoDB, `utf8mb4_general_ci`. Count rows and read the date range
  with `SELECT COUNT(*), MIN(Created_Date), MAX(Created_Date) FROM NYC311`. `Unique_Key` is the PRIMARY KEY. Indexed:
  `Created_Date`, `Problem`, `Borough`, `Status`, `Incident_Zip`, and the four
  lookup ids. Dates are `datetime`.
- `agencies`, `community_boards`, `location_types`,
  `address_types`: surrogate `SMALLINT UNSIGNED` PK, unique name, each
  referenced by a FOREIGN KEY from `NYC311`. `location_types` grows as the API
  feed introduces new values; the loader adds them before upserting.
- `etl_watermark`: one row per source, the `:updated_at` high-water mark for
  incremental loads. `etl_sweep_progress`: one row per completed
  `created_date` window of a bulk sweep, PK `(source, window_start)`. Both are
  written by the loader inside the same transaction as the data they describe;
  do not hand-edit either to "fix" a load.
- There is no scratch table. Create one from `SHOW CREATE TABLE` when you need
  to rehearse DDL, and drop it afterwards.

A full-table aggregate ran about 10 s warm and 41 s cold after the buffer pool
was raised to 20 GB on 2026-08-25, against about 240 s before.

## History and remaining defects

Rebuilt 2026-08-25/26. The table was dropped and recreated with `Unique_Key` as
PRIMARY KEY and `datetime` date columns, reimported from the 14.5 GB source
(37.7 min), indexed, then normalized against the four lookup tables.

Two lessons from that work, both worth keeping:

- The original import wrote **100% NULL into all four date columns** for years
  without anyone noticing, because `pd.to_datetime(..., errors='coerce')` turned
  a total format mismatch into silent NaT. Verify a load by checking null rates
  on the columns you just populated. Absence of an error is not evidence of
  success.
- Measured costs on this table (21 M rows, 20 GB buffer pool): a `SELECT
  DISTINCT` pass ~110 s per column; `ALTER ... MODIFY` on four columns 876 s
  (a full rebuild, most of it re-creating secondary indexes); a four-way
  `UPDATE ... LEFT JOIN` 662 s; building four indexes plus four FK constraints
  554 s. Budget in tens of minutes, not seconds, and run them in the background.

Remaining, none urgent:

1. `X_Coordinate_State_Plane` / `Y_Coordinate_State_Plane` are `varchar` and
   need casting; `BBL` is a `double` where it should be an identifier;
   `Incident_Zip` is `varchar(255)`. Import artifacts from the original schema.
2. Coverage: see CLAUDE.md, "Data". Read the end of the range with `SELECT
   MAX(Created_Date) FROM NYC311`.
3. `information_schema` size and row figures lag a bulk load. Run
   `ANALYZE TABLE` after one, and do not quote `table_rows` as a count.

## Lessons from the 2026-09-06 backfill

CLAUDE.md has the full account, under "Never page a large sweep with `$offset`" and
"A watermark must be earned". The two rules that follow from it:

- Never page a large sweep with `$offset` over `:updated_at` order; it silently
  loses rows. Sweep by narrow `created_date` windows.
- Reconcile against the source, not against the absence of errors. A load can
  commit cleanly and pass every orphan check while the table is thousands of rows
  short.

## Changing this table

- A `mysqldump` of `NYC311` is slow; prefer a copy of the table over hoping.
- A rebuild is a multi-minute-to-hour operation; run it in the background.
- Indexes are already a large share of the total size (see `SHOW TABLE STATUS`
  after `ANALYZE TABLE`); justify each by the query it serves.

## Imports

Load from the canonical CSV that CLAUDE.md, "Source data", names, not from the
sample files it rules out. The file is UTF-8 with quoted fields, original NYC
column names, and dates as `05/09/2026 02:32:59 AM`.

- `LOAD DATA LOCAL INFILE` with a column list and user variables, parsing
  through `STR_TO_DATE(@created, '%m/%d/%Y %h:%i:%s %p')`; verified against the
  real file's format.
- Always read `SHOW WARNINGS` after a load and report the count. A load that
  reports success while emitting millions of warnings is the failure mode that
  produced defect 1.
- Confirm the loaded result before declaring success: row count, plus null rate
  on every column you just populated. Do not trust the absence of an error.
- Disable keys or add indexes after the load rather than during it, and restore
  them before reporting done.

## The lookup tables

`agencies`, `community_boards`, `location_types`, `address_types` and the
`agency_id`/`cb_id`/`lt_id`/`at_id` columns exist partly as a normalization
exercise, not only as a storage optimization. Treat them as a deliberate design
choice: maintain them, and do not propose collapsing them back into the text
columns because an index would be faster. If a normalization question comes up,
explain the tradeoff rather than routing around it.
