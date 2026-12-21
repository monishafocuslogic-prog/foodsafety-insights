# FoodSafety Insights — Part 4: SQL Analytical Layer

## Executive Summary
- **Relational Schema & Integrity:** Models four core tables (`establishments`, `inspections`, `violations`, `violation_codes`) in SQLite with primary keys, foreign keys (`PRAGMA foreign_keys = ON`), check constraints, and indexes.
- **Fan-Out Protection:** Pre-aggregates violation counts and critical violation flags per `inspection_id` in CTEs prior to joining with `inspections` and `establishments`, preventing row/score duplication across multi-violation inspections.
- **Analytical Scope (Q1–Q18):** Covers table row-count sanity checks (`7,600` establishments, `79` violation codes, `31,984` inspections, `102,350` violations), score distributions, grades, inspection types, fan-out-safe borough/yearly trends, cuisine rankings, `DENSE_RANK()`, `ROW_NUMBER()`, `LAG()`, 3-inspection rolling moving averages (`ROWS BETWEEN 2 PRECEDING AND CURRENT ROW`), borough vs. citywide averages, borough violation shares, multi-outlet vs. single-outlet comparisons, above-average violation inspections, and repeat critical-violation establishments.
- **SQL vs. Pandas Cross-Check:** Verified numerical parity between SQLite and Pandas—both yield an average inspection score of **18.0297** (across `31,325` scored inspections) and **48,056** total critical violations, with full outputs saved in `query_outputs.txt`.
- **Data Quality Observations:** Query results highlight unstandardized casing (`A`/`a`, borough name variants), mixed date string formats, and extreme score outliers (`9999.0`), reinforcing the need for defensive aggregations and explicit null/filter handling.

## SQL Dialect Notes (SQLite vs. PostgreSQL)
- **Dates & Period Extraction:** SQLite stores dates as ISO `TEXT` and uses `SUBSTR(inspection_date, 1, 7)` / `SUBSTR(inspection_date, 1, 4)`; PostgreSQL uses native `DATE` / `TIMESTAMPTZ` columns with `DATE_TRUNC(...)` or `TO_CHAR(...)`.
- **Flags & Conditional Counts:** SQLite uses `INTEGER` (`0`/`1`) for `critical_flag` with `SUM(...)` and `CASE WHEN`; PostgreSQL supports `BOOLEAN` or `SMALLINT` along with `FILTER (WHERE ...)` aggregates.
- **Division & Rounding:** SQLite uses `100.0 * ...` to enforce floating-point division and `ROUND(expr, n)`; PostgreSQL supports `ROUND(numeric_val, n)` directly on `NUMERIC` types.
- **Window Functions:** `DENSE_RANK()`, `ROW_NUMBER()`, `LAG()`, and `AVG(...) OVER (...)` follow standard SQL and work cleanly in both SQLite (3.25+) and PostgreSQL.

## How to Reproduce
1. Checkout the `part4-sql` branch in `foodsafety-insights`.
2. Ensure `establishments.csv`, `inspections.csv`, `violations.csv`, and `violation_codes.csv` are present in your working directory (or Google Colab workspace).
3. Run the Python/SQLite execution and Pandas cross-check script against `part4_sql/schema.sql` and `part4_sql/queries.sql` to generate `query_outputs.txt`.
