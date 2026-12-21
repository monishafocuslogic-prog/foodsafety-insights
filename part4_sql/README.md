# FoodSafety Insights — Part 4: SQL Analytical Layer

## Briefing & Executive Summary
- **Core Dataset Footprint:** Across the four relational tables, there are **7,600** establishments, **79** violation codes, **31,984** inspections, and **102,350** violations (`Q1`).
- **Inspection Score & Cross-Check Parity:** Across **31,325** scored inspections, the average inspection score is **18.03** (exact cross-check: **18.0297** in both SQLite and Pandas, with **48,056** total critical violations), ranging from `0.0` to a `9999.0` outlier (`Q2` & Cross-Check).
- **Fan-Out Safe Aggregations:** Pre-aggregating violation counts and critical flags per `inspection_id` in CTEs (`viol_per_insp`, `est_viol_counts`, `insp_crit`) before joining with `inspections` and `establishments` avoids inflating scores or violation totals across multi-violation inspections (`Q5`, `Q9`, `Q15`, `Q18`).
- **Outlet & Repeat-Risk Findings:** Multi-outlet establishments (`2,201` establishments, `8,643` inspections) record a slightly higher average score (**18.35**) than single-outlet establishments (`5,393` establishments, `22,682` inspections; avg score **17.91**) (`Q16`). Meanwhile, high-risk repeat offenders (`Q18`) and top violation drivers such as `T01` (*Cold food held above safe temperature*, `7,595` occurrences, `98.6%` critical) and `M01` (*Floors, walls or ceilings dirty or damaged*, `7,231` occurrences) pinpoint key inspection focus areas (`Q7`).
- **Data Quality Observations:** Query results surface unstandardized casing (`A`/`a`, `fried chicken`/`Fried Chicken`/`ITALIAN`), inconsistent borough labels/spellings (`Westbrook`/`westbrook`/`WESTBROOK`/`W'brook`, `Old Qtr`/`Old Quarter`/`old quarter`), mixed raw date string prefixes in unparsed string slicing (`Q8`/`Q9`), and extreme score values (`9999.0`), reinforcing defensive filtering and standardization in downstream pipelines.

## SQL Dialect Notes (SQLite vs. PostgreSQL)
- **Date & Period Extraction:** SQLite stores dates as text and slices prefixes with `SUBSTR(inspection_date, 1, 7)` / `SUBSTR(inspection_date, 1, 4)`; PostgreSQL uses native `DATE` / `TIMESTAMP` types with `DATE_TRUNC(...)` or `TO_CHAR(...)`.
- **Flags & Conditional Counts:** SQLite uses integer flags (`0`/`1`) with `SUM(critical_flag)` and `CASE WHEN`; PostgreSQL supports `BOOLEAN` or `SMALLINT` along with `FILTER (WHERE ...)` aggregates.
- **Division & Rounding:** SQLite uses `100.0 * ...` to enforce floating-point division and `ROUND(expr, n)`; PostgreSQL supports `ROUND(numeric_val, n)` directly on `NUMERIC` expressions.
- **Window Functions:** `DENSE_RANK()`, `ROW_NUMBER()`, `LAG()`, and `AVG(...) OVER (...)` follow standard SQL and execute cleanly in both SQLite (3.25+) and PostgreSQL.

## How to Reproduce
1. Open `foodsafety-insights/part4_sql/` on the `main` branch.
2. Verify the cleaned CSV datasets exist under `part4_sql/data/`.
3. Execute `part4_sql_runner.ipynb` (or run `schema.sql` followed by `queries.sql` in SQLite) to reproduce `Q1–Q18` and the SQL vs. Pandas parity check.

## Queries & Outputs (Q1–Q18)

### Q1 — Total counts across core tables
*Join Justification: Single-table counts for baseline sanity check.*

#### SQL Query
```sql
SELECT 'establishments' AS table_name, COUNT(*) AS row_count FROM establishments
UNION ALL
SELECT 'violation_codes', COUNT(*) FROM violation_codes
UNION ALL
SELECT 'inspections', COUNT(*) FROM inspections
UNION ALL
SELECT 'violations', COUNT(*) FROM violations;
Text Output
Plaintext
=== Query #1 (4 rows) ===
     table_name  row_count
 establishments       7600
violation_codes         79
    inspections      31984
     violations     102350
Q2 — Inspection score distribution summary (non-null scores)
Join Justification: Single-table aggregation on inspections.

SQL Query
SQL
SELECT
    COUNT(*) AS scored_inspections,
    ROUND(AVG(score), 2) AS avg_score,
    ROUND(MIN(score), 2) AS min_score,
    ROUND(MAX(score), 2) AS max_score
FROM inspections
WHERE score IS NOT NULL;
Text Output
Plaintext
=== Query #2 (1 rows) ===
 scored_inspections  avg_score  min_score  max_score
              31325      18.03        0.0     9999.0
Q3 — Inspection count and average score by grade
Join Justification: Single-table grouping on inspections.

SQL Query
SQL
SELECT
    COALESCE(grade, 'UNGRADED') AS grade,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
GROUP BY COALESCE(grade, 'UNGRADED')
ORDER BY inspection_count DESC;
Text Output
Plaintext
=== Query #3 (19 rows) ===
         grade  inspection_count  avg_score
             A             18681      10.67
             Z              5841      26.49
             B              1677      25.28
             N              1545      30.62
             P               796      54.03
             z               789      39.59
 Grade Pending               733      28.17
      UNGRADED               655      13.97
             C               505      38.70
Not Yet Graded               289      15.75
             a               262       6.09
            A                119       7.08
            Z                 29      28.45
             b                22      19.20
             n                19       9.84
            B                  9      16.78
            N                  5      55.00
             c                 4      42.25
            C                  4      32.50
Q4 — Inspection volume and average score by inspection_type
Join Justification: Single-table grouping on inspections.

SQL Query
SQL
SELECT
    COALESCE(inspection_type, 'UNKNOWN') AS inspection_type,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
GROUP BY COALESCE(inspection_type, 'UNKNOWN')
ORDER BY inspection_count DESC;
Text Output
Plaintext
=== Query #4 (9 rows) ===
      inspection_type  inspection_count  avg_score
      Cycle / Initial             20731      18.30
Cycle / Re-inspection              8326      15.54
 Pre-permit / Initial              1820      28.36
      CYCLE / INITIAL               420      17.58
        Cycle/Initial               320      12.58
CYCLE / RE-INSPECTION               172      11.30
  Cycle/Re-inspection               119      13.05
 PRE-PERMIT / INITIAL                45      17.98
   Pre-permit/Initial                31      15.87
Q5 — Borough risk summary (FAN-OUT SAFE: pre-aggregate violations per inspection first)
Join Justification: LEFT JOIN establishments -> inspections keeps establishments with zero inspections; pre-aggregated violation counts prevent multiplying inspection scores across multiple violations.

SQL Query
SQL
WITH viol_per_insp AS (
    SELECT
        inspection_id,
        COUNT(*) AS violation_count,
        SUM(critical_flag) AS critical_violations
    FROM violations
    GROUP BY inspection_id
)
SELECT
    e.borough,
    COUNT(DISTINCT e.est_id) AS establishments_count,
    COUNT(i.inspection_id) AS inspections_count,
    ROUND(AVG(i.score), 2) AS avg_score,
    COALESCE(SUM(v.violation_count), 0) AS total_violations,
    COALESCE(SUM(v.critical_violations), 0) AS total_critical_violations
FROM establishments e
LEFT JOIN inspections i ON e.est_id = i.est_id
LEFT JOIN viol_per_insp v ON i.inspection_id = v.inspection_id
GROUP BY e.borough
ORDER BY avg_score DESC;
Text Output
Plaintext
=== Query #5 (33 rows) ===
        borough  establishments_count  inspections_count  avg_score  total_violations  total_critical_violations
     Westbrook                     71                285      48.81               893                        426
    Northfield                     87                358      41.37              1129                        532
      SOUTHGATE                   100                423      40.82              1470                        689
        Old Qtr                    96                392      37.23              1126                        536
      Southgate                  1098               4740      24.64             15372                       7192
      westbrook                    59                251      19.07               831                        392
    Old Quarter                   904               3694      17.73             11353                       5326
 Harbor Heights                  1245               5264      16.26             17087                       8005
      Westbrook                   827               3435      16.01             10845                       5068
     Northfield                  1162               4990      15.91             16056                       7515
     NORTHFIELD                    97                427      15.45              1363                        650
    North Field                   101                413      14.99              1323                        667
Harbor  Heights                    93                401      14.93              1408                        643
 HARBOR HEIGHTS                    80                338      14.49              1137                        566
     West Brook                    67                268      14.14               862                        408
        Unknown                    25                116      14.08               407                        199
      WESTBROOK                    73                309      13.98              1014                        479
        S. Gate                    92                371      13.83              1197                        552
      southgate                    93                376      13.76              1240                        560
 harbor heights                   108                457      13.76              1509                        729
Harbour Heights                    91                412      13.36              1385                        637
    OLD QUARTER                    75                310      13.26              1034                        491
     Harbor Hts                    94                429      13.22              1345                        614
   Old Quarter                     91                403      13.02              1286                        595
     northfield                    97                384      12.87              1249                        605
        Missing                    32                135      12.85               457                        202
      Southgate                   101                401      12.82              1301                        608
    Old-Quarter                    83                338      12.41              1047                        521
    old quarter                    84                340      12.40              1035                        474
  HarborHeights                   107                448      12.27              1366                        650
     South Gate                    87                354      12.18              1087                        495
        N'field                   106                414      12.11              1264                        602
        W'brook                    74                308      11.64               872                        428
Q6 — Top 10 cuisines by average score (minimum 30 scored inspections)
Join Justification: INNER JOIN establishments & inspections so only scored inspections are averaged.

SQL Query
SQL
SELECT
    e.cuisine,
    COUNT(i.inspection_id) AS scored_inspections,
    ROUND(AVG(i.score), 2) AS avg_score
FROM establishments e
INNER JOIN inspections i ON e.est_id = i.est_id
WHERE i.score IS NOT NULL
GROUP BY e.cuisine
HAVING COUNT(i.inspection_id) >= 30
ORDER BY avg_score DESC
LIMIT 10;
Text Output
Plaintext
=== Query #6 (10 rows) ===
          cuisine  scored_inspections  avg_score
   Fried Chicken                   94     121.03
          ITALIAN                 111     104.48
    fried chicken                 132      90.40
             thai                 142      79.80
        American                  154      78.84
            Greek                 300      47.60
Ice Cream/Dessert                 357      38.60
         Japanese                 454      34.61
    Sushi/Raw Bar                 619      33.23
          Seafood                 740      30.35
Q7 — Most frequent violation codes and critical share
Join Justification: LEFT JOIN violations to violation_codes preserves code metadata even if unused.

SQL Query
SQL
SELECT
    vc.violation_code,
    vc.description,
    COUNT(v.violation_id) AS occurrence_count,
    ROUND(100.0 * SUM(v.critical_flag) / NULLIF(COUNT(v.violation_id), 0), 1) AS critical_pct
FROM violation_codes vc
LEFT JOIN violations v ON vc.violation_code = v.violation_code
GROUP BY vc.violation_code, vc.description
ORDER BY occurrence_count DESC
LIMIT 10;
Text Output
Plaintext
=== Query #7 (10 rows) ===
violation_code                                    description  occurrence_count  critical_pct
           T01          Cold food held above safe temperature              7595          98.6
           M01     Floors, walls or ceilings dirty or damaged              7231           0.0
           C02             Food-contact surface not sanitised              5740          98.6
           H03 Hair restraint or clean outer garments lacking              4954           0.0
           M05                       Equipment not maintained              4901           0.0
           H01         Hand-wash station lacks soap or towels              4835          98.7
           M04                    Garbage not properly stored              4470           0.0
           P03                   Pest entry points not sealed              4318           0.0
           T02           Hot food held below safe temperature              4180          98.7
           C01      Raw and ready-to-eat food stored together              4069          98.6
Q8 — Monthly inspection volume and average score trend
Join Justification: Single-table time-series aggregation using YYYY-MM prefix.

SQL Query
SQL
SELECT
    SUBSTR(inspection_date, 1, 7) AS year_month,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
WHERE inspection_date IS NOT NULL AND score IS NOT NULL
GROUP BY SUBSTR(inspection_date, 1, 7)
ORDER BY year_month;
Text Output
Plaintext
=== Query #8 (1112 rows) ===
year_month  inspection_count  avg_score
   01-Apr-                 8      13.00
   01-Aug-                 7       7.71
   01-Dec-                 7      17.29
   01-Feb-                11      10.36
   01-Jan-                 4       9.50
   01-Jul-                 9      12.33
   01-Jun-                 9      24.00
   01-Mar-                12       9.08
   01-May-                 9      17.33
   01-Nov-                14       7.36
   01-Oct-                 7     149.43
   01-Sep-                 9      14.11
   01/01/2                14      12.71
   01/02/2                18      10.33
   01/03/2                24      10.08
   01/04/2                19      12.21
   01/05/2                12      15.25
   01/06/2                16      14.00
   01/07/2                17      13.24
   01/08/2                10       5.80
   01/09/2                16      11.81
   01/10/2                18      12.78
   01/11/2                15      10.53
   01/12/2                17       8.88
   01/13/2                20      64.05
   01/14/2                24      19.04
   01/15/2                17      11.59
   01/16/2                10      10.70
   01/17/2                19       8.74
   01/18/2                15      10.73
   01/19/2                16       8.88
   01/20/2                21      15.67
   01/21/2                15      10.27
   01/22/2                17       8.88
   01/23/2                24      12.75
   01/24/2                13      15.38
   01/25/2                27      14.74
   01/26/2                23      13.17
   01/27/2                25      11.48
   01/28/2                19      14.53
   01/29/2                21      10.81
   01/30/2                11      11.45
   01/31/2                19       9.11
... (1112 rows total; see query_outputs.txt for full output)
Q9 — Yearly inspection performance & critical violation totals (FAN-OUT SAFE)
Join Justification: Pre-aggregated CTE per inspection_id joined to inspections.

SQL Query
SQL
WITH viol_per_insp AS (
    SELECT
        inspection_id,
        COUNT(*) AS violation_count,
        SUM(critical_flag) AS critical_violations
    FROM violations
    GROUP BY inspection_id
)
SELECT
    SUBSTR(i.inspection_date, 1, 4) AS inspection_year,
    COUNT(i.inspection_id) AS inspections_count,
    ROUND(AVG(i.score), 2) AS avg_score,
    COALESCE(SUM(v.critical_violations), 0) AS critical_violations
FROM inspections i
LEFT JOIN viol_per_insp v ON i.inspection_id = v.inspection_id
WHERE i.inspection_date IS NOT NULL
GROUP BY SUBSTR(i.inspection_date, 1, 4)
ORDER BY inspection_year;
Text Output
Plaintext
=== Query #9 (308 rows) ===
inspection_year  inspections_count  avg_score  critical_violations
           01-A                 15      10.53                   15
           01-D                  7      17.29                   15
           01-F                 12      10.36                   15
           01-J                 23      16.59                   46
           01-M                 21      12.62                   35
           01-N                 14       7.36                   12
           01-O                  7     149.43                    7
           01-S                  9      14.11                   17
           01/0                165      11.76                  217
           01/1                174      17.84                  252
           01/2                211      12.83                  327
           01/3                 31       9.97                   30
...
           2022               5473      21.11                 8279
           2023               3881      17.20                 6337
           2024               4510      15.96                 6605
           2025               4484      21.94                 6504
... (308 rows total; see query_outputs.txt for full output)
Q10 — Rank establishments within each borough by average score (min 3 inspections)
Join Justification: INNER JOIN keeps establishments with scored inspections; CTE isolates aggregates.

SQL Query
SQL
WITH est_metrics AS (
    SELECT
        e.est_id,
        e.name,
        e.borough,
        e.cuisine,
        COUNT(i.inspection_id) AS inspection_count,
        ROUND(AVG(i.score), 2) AS avg_score
    FROM establishments e
    INNER JOIN inspections i ON e.est_id = i.est_id
    WHERE i.score IS NOT NULL
    GROUP BY e.est_id, e.name, e.borough, e.cuisine
    HAVING COUNT(i.inspection_id) >= 3
)
SELECT
    borough,
    est_id,
    name,
    cuisine,
    inspection_count,
    avg_score,
    DENSE_RANK() OVER (PARTITION BY borough ORDER BY avg_score DESC) AS borough_risk_rank
FROM est_metrics
ORDER BY borough, borough_risk_rank, name
LIMIT 25;
Text Output
Plaintext
=== Query #10 (25 rows) ===
   borough   est_id                  name           cuisine  inspection_count  avg_score  borough_risk_rank
 Southgate 24216372            Hidden Fox     fried chicken                 4      35.00                  1
 Southgate 86615261   Wandering Cart Cafe           Unknown                 8      33.88                  2
 Southgate 60297387    Harvest Lark House    Middle Eastern                 7      29.57                  3
 Southgate 40797651      Gentle Lark Cafe     Fried Chicken                 4      27.50                  4
 Southgate 91203034    Salty Kettle House         caribbean                 6      27.00                  5
 Southgate 21796229         Hearth Larder              Thai                 3      26.33                  6
 Southgate 46249101      Happy Cart Grill     Mediterranean                 4      25.75                  7
 Southgate 48491207         Copper Cellar           Italian                 4      24.00                  8
 Southgate 54712099 Ivory Lantern Kitchen    Fried Chicken                  5      23.00                  9
 Southgate 72185740            Windy Lark   Sandwiches/Deli                 7      21.29                 10
 Southgate 34492601   Crimson Porch Grill           Seafood                 3      18.33                 11
 Southgate 80830372             MetroWrap             Pizza                 4      18.25                 12
 Southgate 57599272           Silver Cove             Pizza                 6      18.00                 13
 Southgate 98278187       Quiet Wren & Co           Chinese                 5      17.60                 14
 Southgate 45693393    Gentle Acorn Cafe           Mexican                  6      17.17                 15
 Southgate 55095788              PureWrap     Fried Chicken                 4      17.00                 16
 Southgate 73626045          Fresh Cellar   sandwiches/deli                 7      16.57                 17
 Southgate 80824200      Cozy Wagon House Ice Cream/Dessert                 4      16.25                 18
 Southgate 25506226       Jade Spoon & Co          American                 3      16.00                 19
 Southgate 17692872           Little Plum           Chinese                 5      16.00                 19
 Southgate 25980306              MegaBowl          Burgers                  5      16.00                 19
 Southgate 14464601     Evening Door & Co          barbecue                 5      15.60                 20
 Southgate 19706929    Noble Compass Cafe  Bagels/Breakfast                 5      15.60                 20
 Southgate 56430055       Plain Fig House             Thai                  5      15.20                 21
 Southgate 45240490              MegaBrew             Pizza                 4      14.75                 22
Q11 — Latest inspection per establishment using ROW_NUMBER() window function
Join Justification: LEFT JOIN keeps all establishments; ROW_NUMBER picks most recent inspection.

SQL Query
SQL
WITH ranked_inspections AS (
    SELECT
        e.est_id,
        e.name,
        e.borough,
        i.inspection_id,
        i.inspection_date,
        i.score,
        i.grade,
        ROW_NUMBER() OVER (
            PARTITION BY e.est_id
            ORDER BY i.inspection_date DESC, i.inspection_id DESC
        ) AS rn
    FROM establishments e
    LEFT JOIN inspections i ON e.est_id = i.est_id
)
SELECT
    est_id,
    name,
    borough,
    inspection_id,
    inspection_date,
    score,
    grade
FROM ranked_inspections
WHERE rn = 1
ORDER BY score DESC
LIMIT 20;
Text Output
Plaintext
=== Query #11 (20 rows) ===
  est_id                   name         borough inspection_id    inspection_date  score grade
23281653             PrimeGrill         Old Qtr       4021826        23-Sep-2024 9999.0     A
35276319    Hearth Ember Bistro     Old Quarter       4031047         2025-11-22 9999.0     A
54295500       Jade Table Grill       Westbrook       4029089         2025-08-23 9999.0     A
57275613               FastWrap  Harbor Heights       4012183      July 15, 2023  999.0     A
64708190     Grand Plum Eatery        Westbrook       4002932        30-Apr-2022  999.0     A
80050495    Evening Stove Grill  Harbor Heights       4026788       May 12, 2025  999.0     P
35977784             QuickStack      Westbrook        4029726 September 20, 2025  300.0     N
45375023      Fair Skillet Cafe       Westbrook        4019502         2024-06-09  300.0     A
77910278           Cedar Anchor       WESTBROOK        4014167         2023-10-04  300.0     A
81085435     Gilded Pantry & Co Harbor  Heights       4027608         2025-06-19  300.0     A
90930665           Tender Alley       Southgate       4002716        23-Apr-2022  300.0     A
38674856            Royal Heron       Westbrook        4015216         2023-11-17  250.0     A
59942564 Hearth Orchard Kitchen  Harbor Heights       4004583      June 30, 2022  250.0     B
63234066    Zesty Corner Eatery      Northfield       4030069         2025-10-03  250.0     A
91079871             DAILY OVEN       Westbrook        4028750         2025-08-09  250.0     A
12386268      Noble Brook House         S. Gate       4012407           20230726  188.0     A
24557119   Plain Terrace Eatery      Northfield       4029012         2025-08-20  188.0     A
48968642       Sweet Ember & Co Harbor  Heights       4014930         11/04/2023  188.0     a
75385385       Fresh Door Grill     Old Quarter       4012382         2023-07-24  188.0     A
92729619            Humble Mill      Northfield       4024309         2025-01-19   76.0     N
Q12 — Score change vs previous inspection per establishment using LAG()
Join Justification: INNER JOIN on scored inspections ordered chronologically per establishment.

SQL Query
SQL
WITH scored_history AS (
    SELECT
        e.est_id,
        e.name,
        i.inspection_id,
        i.inspection_date,
        i.score,
        LAG(i.score) OVER (
            PARTITION BY e.est_id
            ORDER BY i.inspection_date, i.inspection_id
        ) AS prev_score
    FROM establishments e
    INNER JOIN inspections i ON e.est_id = i.est_id
    WHERE i.score IS NOT NULL
)
SELECT
    est_id,
    name,
    inspection_date,
    score,
    prev_score,
    ROUND(score - prev_score, 2) AS score_delta
FROM scored_history
WHERE prev_score IS NOT NULL
ORDER BY ABS(score - prev_score) DESC
LIMIT 20;
Text Output
Plaintext
=== Query #12 (20 rows) ===
  est_id                  name inspection_date  score  prev_score  score_delta
35276319   Hearth Ember Bistro      2025-11-22 9999.0         0.0       9999.0
85393657     Royal Pantry Cafe      2022-01-08    0.0      9999.0      -9999.0
39893431    Fair Pantry Eatery      2024-01-30 9999.0         2.0       9997.0
85393657     Royal Pantry Cafe      10/19/2025 9999.0         2.0       9997.0
51788693        Red Basil Cafe      2025-01-17    3.0      9999.0      -9996.0
54295500      Jade Table Grill      2025-08-23 9999.0         3.0       9996.0
73813342   Velvet Spoon Bistro      2022/03/31    7.0      9999.0      -9992.0
56731246              Red Key         20230805    9.0      9999.0      -9990.0
80114944   Silver Griddle Cafe      2025-08-27    9.0      9999.0      -9990.0
56731246              Red Key       2022-07-10 9999.0        14.0       9985.0
51788693        Red Basil Cafe      2025-01-07 9999.0        15.0       9984.0
73915906            RAPIDROAST      2023-10-13 9999.0        15.0       9984.0
73915906            RAPIDROAST      2025-03-17   17.0      9999.0      -9982.0
73813342   Velvet Spoon Bistro      2022-01-23 9999.0        19.0       9980.0
23281653            PrimeGrill     23-Sep-2024 9999.0        20.0       9979.0
30969440    Golden Window & Co      2022-05-09   21.0      9999.0      -9978.0
55505405         Gilded Harbor      2024-03-24   25.0      9999.0      -9974.0
86128209 Spiced Compass Bistro     20-Sep-2025   27.0      9999.0      -9972.0
80114944   Silver Griddle Cafe      2025-08-18 9999.0        35.0       9964.0
39893431    Fair Pantry Eatery      2024-03-03   52.0      9999.0      -9947.0
Q13 — Rolling 3-inspection moving average score per establishment
Join Justification: Single-table window frame over scored inspections ordered by date.

SQL Query
SQL
SELECT
    est_id,
    inspection_id,
    inspection_date,
    score,
    ROUND(
        AVG(score) OVER (
            PARTITION BY est_id
            ORDER BY inspection_date, inspection_id
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        ),
        2
    ) AS rolling_3_insp_avg
FROM inspections
WHERE score IS NOT NULL
ORDER BY est_id, inspection_date
LIMIT 20;
Text Output
Plaintext
=== Query #13 (20 rows) ===
  est_id inspection_id inspection_date  score  rolling_3_insp_avg
10000077       4001828      03/23/2022   19.0               19.00
10000077       4020675     04-Aug-2024    2.0               10.50
10000077       4019536      06/11/2024   33.0               18.00
10000077       4014529      10/19/2023    8.0               14.33
10000077       4020194     12-Jul-2024   19.0               20.00
10000077       4002503      2022-04-16    7.0               11.33
10000077       4013770      2023-09-20   31.0               19.00
10000077       4029443      2025-09-09   15.0               17.67
10000077       4029801        20250923    6.0               17.33
10036941       4005000     14-Jul-2022    6.0                6.00
10036941       4004232      2022-06-17   19.0               12.50
10036941       4013830      2023/09/22   21.0               15.33
10036941       4022704      2024-11-02   13.0               17.67
10036941       4014576     21-Oct-2023    6.0               13.33
10046164       4030684      11/02/2025   19.0               19.00
10046164       4030105      2025-10-05   23.0               21.00
10046164       4028898        20250816   37.0               26.33
10050560       4003334      05/15/2022   14.0               14.00
10050560       4004516      06/28/2022    6.0               10.00
10050560       4026480      2025-04-29    0.0                6.67
Q14 — Borough average score vs citywide average (Window AVG over full partition)
Join Justification: INNER JOIN on scored inspections; window AVG computes citywide benchmark.

SQL Query
SQL
WITH borough_scores AS (
    SELECT
        e.borough,
        COUNT(i.inspection_id) AS scored_inspections,
        ROUND(AVG(i.score), 2) AS borough_avg_score
    FROM establishments e
    INNER JOIN inspections i ON e.est_id = i.est_id
    WHERE i.score IS NOT NULL
    GROUP BY e.borough
)
SELECT
    borough,
    scored_inspections,
    borough_avg_score,
    ROUND(AVG(borough_avg_score) OVER (), 2) AS citywide_avg_of_boroughs,
    ROUND(borough_avg_score - AVG(borough_avg_score) OVER (), 2) AS diff_from_avg
FROM borough_scores
ORDER BY borough_avg_score DESC;
Text Output
Plaintext
=== Query #14 (33 rows) ===
        borough  scored_inspections  borough_avg_score  citywide_avg_of_boroughs  diff_from_avg
     Westbrook                  280              48.81                     17.75          31.06
    Northfield                  347              41.37                     17.75          23.62
      SOUTHGATE                 414              40.82                     17.75          23.07
        Old Qtr                 383              37.23                     17.75          19.48
      Southgate                4636              24.64                     17.75           6.89
      westbrook                 250              19.07                     17.75           1.32
    Old Quarter                3625              17.73                     17.75          -0.02
 Harbor Heights                5148              16.26                     17.75          -1.49
      Westbrook                3373              16.01                     17.75          -1.74
     Northfield                4887              15.91                     17.75          -1.84
     NORTHFIELD                 419              15.45                     17.75          -2.30
    North Field                 405              14.99                     17.75          -2.76
Harbor  Heights                 385              14.93                     17.75          -2.82
 HARBOR HEIGHTS                 331              14.49                     17.75          -3.26
     West Brook                 263              14.14                     17.75          -3.61
        Unknown                 112              14.08                     17.75          -3.67
      WESTBROOK                 305              13.98                     17.75          -3.77
        S. Gate                 362              13.83                     17.75          -3.92
 harbor heights                 451              13.76                     17.75          -3.99
      southgate                 372              13.76                     17.75          -3.99
Harbour Heights                 406              13.36                     17.75          -4.39
    OLD QUARTER                 305              13.26                     17.75          -4.49
     Harbor Hts                 421              13.22                     17.75          -4.53
   Old Quarter                  392              13.02                     17.75          -4.73
     northfield                 379              12.87                     17.75          -4.88
        Missing                 134              12.85                     17.75          -4.90
      Southgate                 392              12.82                     17.75          -4.93
    Old-Quarter                 330              12.41                     17.75          -5.34
    old quarter                 330              12.40                     17.75          -5.35
  HarborHeights                 433              12.27                     17.75          -5.48
     South Gate                 348              12.18                     17.75          -5.57
        N'field                 405              12.11                     17.75          -5.64
        W'brook                 302              11.64                     17.75          -6.11
Q15 — Percentage share of each cuisine's violations within its borough
Join Justification: Fan-out safe CTE counting violations per establishment before window sum.

SQL Query
SQL
WITH est_viol_counts AS (
    SELECT
        e.borough,
        e.cuisine,
        COUNT(v.violation_id) AS viol_count
    FROM establishments e
    LEFT JOIN inspections i ON e.est_id = i.est_id
    LEFT JOIN violations v ON i.inspection_id = v.inspection_id
    GROUP BY e.borough, e.cuisine
)
SELECT
    borough,
    cuisine,
    viol_count,
    SUM(viol_count) OVER (PARTITION BY borough) AS borough_total_violations,
    ROUND(
        100.0 * viol_count / NULLIF(SUM(viol_count) OVER (PARTITION BY borough), 0),
        2
    ) AS pct_of_borough_violations
FROM est_viol_counts
WHERE viol_count > 0
ORDER BY borough, pct_of_borough_violations DESC
LIMIT 25;
Text Output
Plaintext
=== Query #15 (25 rows) ===
   borough           cuisine  viol_count  borough_total_violations  pct_of_borough_violations
 Southgate           Chinese          89                      1301                       6.84
 Southgate   Sandwiches/Deli          81                      1301                       6.23
 Southgate             Pizza          76                      1301                       5.84
 Southgate     Fried Chicken          74                      1301                       5.69
 Southgate          American          71                      1301                       5.46
 Southgate           Unknown          65                      1301                       5.00
 Southgate    Middle Eastern          54                      1301                       4.15
 Southgate         caribbean          44                      1301                       3.38
 Southgate     Mediterranean          43                      1301                       3.31
 Southgate           Italian          37                      1301                       2.84
 Southgate    Fried Chicken           36                      1301                       2.77
 Southgate              Thai          35                      1301                       2.69
 Southgate     fried chicken          32                      1301                       2.46
 Southgate   sandwiches/deli          32                      1301                       2.46
 Southgate   Juice/Smoothies          31                      1301                       2.38
 Southgate           italian          31                      1301                       2.38
 Southgate  Bagels/Breakfast          28                      1301                       2.15
 Southgate          Mexican           26                      1301                       2.00
 Southgate             Greek          26                      1301                       2.00
 Southgate           Mexican           22                      1301                       1.69
 Southgate             Thai           21                      1301                       1.61
 Southgate Ice Cream/Dessert          21                      1301                       1.61
 Southgate           burgers          20                      1301                       1.54
 Southgate          Burgers           19                      1301                       1.46
 Southgate           Seafood          19                      1301                       1.46
Q16 — Multi-outlet vs single-outlet establishments score comparison
Join Justification: INNER JOIN establishments & inspections on scored records.

SQL Query
SQL
SELECT
    CASE WHEN COALESCE(e.group_outlets, 1) > 1 THEN 'Multi-Outlet' ELSE 'Single-Outlet' END AS outlet_type,
    COUNT(DISTINCT e.est_id) AS establishments_count,
    COUNT(i.inspection_id) AS inspections_count,
    ROUND(AVG(i.score), 2) AS avg_score
FROM establishments e
INNER JOIN inspections i ON e.est_id = i.est_id
WHERE i.score IS NOT NULL
GROUP BY outlet_type
ORDER BY avg_score DESC;
Text Output
Plaintext
=== Query #16 (2 rows) ===
  outlet_type  establishments_count  inspections_count  avg_score
 Multi-Outlet                  2201               8643      18.35
Single-Outlet                  5393              22682      17.91
Q17 — Inspections with above-average violation counts (CTE + subquery filter)
Join Justification: Pre-aggregated violation count per inspection avoids row duplication.

SQL Query
SQL
WITH insp_viol AS (
    SELECT
        i.inspection_id,
        i.est_id,
        i.score,
        COUNT(v.violation_id) AS viol_count
    FROM inspections i
    LEFT JOIN violations v ON i.inspection_id = v.inspection_id
    GROUP BY i.inspection_id, i.est_id, i.score
)
SELECT
    inspection_id,
    est_id,
    score,
    viol_count
FROM insp_viol
WHERE viol_count > (SELECT AVG(viol_count) FROM insp_viol)
ORDER BY viol_count DESC, score DESC
LIMIT 20;
Text Output
Plaintext
=== Query #17 (20 rows) ===
inspection_id   est_id  score  viol_count
      4012356 61795549   76.0          16
      4024309 92729619   76.0          16
      4003856 37679704   73.0          16
      4011723 73255584   73.0          16
      4021945 47829552   73.0          16
      4025836 77978041   73.0          16
      4011495 16712673   72.0          16
      4013585 96954542   72.0          16
      4016102 58125275   72.0          16
      4004109 64750149   71.0          16
      4012249 87997436   71.0          16
      4014052 78446303   71.0          16
      4021654 17870728   71.0          16
      4022130 20733607   71.0          16
      4030297 94080283   71.0          16
      4001751 31065390   70.0          16
      4008922 92920910   70.0          16
      4012293 73556499   70.0          16
      4015558 64746179   70.0          16
      4018305 62628617   70.0          16
Q18 — Top repeat high-risk establishments (2+ inspections with critical violations)
Join Justification: Fan-out safe aggregation joining establishments -> inspections -> pre-agg violations.

SQL Query
SQL
WITH insp_crit AS (
    SELECT
        inspection_id,
        SUM(critical_flag) AS crit_count
    FROM violations
    GROUP BY inspection_id
)
SELECT
    e.est_id,
    e.name,
    e.borough,
    e.cuisine,
    COUNT(i.inspection_id) AS total_inspections,
    SUM(CASE WHEN COALESCE(ic.crit_count, 0) > 0 THEN 1 ELSE 0 END) AS inspections_with_critical,
    COALESCE(SUM(ic.crit_count), 0) AS total_critical_violations,
    ROUND(AVG(i.score), 2) AS avg_score
FROM establishments e
INNER JOIN inspections i ON e.est_id = i.est_id
LEFT JOIN insp_crit ic ON i.inspection_id = ic.inspection_id
GROUP BY e.est_id, e.name, e.borough, e.cuisine
HAVING SUM(CASE WHEN COALESCE(ic.crit_count, 0) > 0 THEN 1 ELSE 0 END) >= 2
ORDER BY total_critical_violations DESC, avg_score DESC
LIMIT 15;
Text Output
Plaintext
=== Query #18 (15 rows) ===
  est_id                    name        borough         cuisine  total_inspections  inspections_with_critical  total_critical_violations  avg_score
62872507     Morning Cellar Cafe     Northfield         Italian                  9                          9                         45      44.00
13216666              Crisp Lark    old quarter          Korean                 12                         11                         43      27.92
12361207        Smoky Cart Grill Harbor Heights Juice/Smoothies                 10                         10                         42      32.40
52085333          Wandering Dune    Old Quarter   Sushi/Raw Bar                 13                         13                         42      26.46
69809217      Tender Heron House     South Gate         CHINESE                 13                         12                         41      26.62
56619405        Wandering Clover     Northfield Juice/Smoothies                 13                         11                         40      23.92
64750149           Salty Terrace Harbor Heights           Pizza                 11                          9                         39      30.20
40229470 Morning Sparrow Kitchen harbor heights         Seafood                 10                         10                         38      31.30
39913145      Merry Clover House    Old Quarter         Chinese                  8                          8                         37      38.75
11444424         Urban Mill Cafe HARBOR HEIGHTS         Mexican                 12                         11                         37      22.45
16282961        Smoky Plum House      Southgate   Fried Chicken                  9                          9                         36      34.78
36768418    Hidden Cellar Bistro     Harbor Hts   Fried Chicken                  9                          9                         36      31.78
98735531     Cozy Cellar Kitchen Harbor Heights         Mexican                 10                          10                         36      31.40
21521486       Humble Bison & Co      Southgate Sandwiches/Deli                 10                          8                         36      28.90
45863343             Cedar Brook     Northfield        Barbecue                  8                          6                         35      33.88
SQLite vs. Pandas Cross-Check
Plaintext
Cross-Check -> SQL Avg Score: 18.0297 vs Pandas: 18.0297 | SQL Critical Violations: 48056 vs Pandas: 48056
