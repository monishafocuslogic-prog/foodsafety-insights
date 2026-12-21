-- Q1: Total counts across core tables
-- Join Justification: Single-table counts for baseline sanity check.
SELECT 'establishments' AS table_name, COUNT(*) AS row_count FROM establishments
UNION ALL
SELECT 'violation_codes', COUNT(*) FROM violation_codes
UNION ALL
SELECT 'inspections', COUNT(*) FROM inspections
UNION ALL
SELECT 'violations', COUNT(*) FROM violations;

-- Q2: Inspection score distribution summary (non-null scores)
-- Join Justification: Single-table aggregation on inspections.
SELECT
    COUNT(*) AS scored_inspections,
    ROUND(AVG(score), 2) AS avg_score,
    ROUND(MIN(score), 2) AS min_score,
    ROUND(MAX(score), 2) AS max_score
FROM inspections
WHERE score IS NOT NULL;

-- Q3: Inspection count and average score by grade
-- Join Justification: Single-table grouping on inspections.
SELECT
    COALESCE(grade, 'UNGRADED') AS grade,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
GROUP BY COALESCE(grade, 'UNGRADED')
ORDER BY inspection_count DESC;

-- Q4: Inspection volume and average score by inspection_type
-- Join Justification: Single-table grouping on inspections.
SELECT
    COALESCE(inspection_type, 'UNKNOWN') AS inspection_type,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
GROUP BY COALESCE(inspection_type, 'UNKNOWN')
ORDER BY inspection_count DESC;

-- Q5: Borough risk summary (FAN-OUT SAFE: pre-aggregate violations per inspection first)
-- Join Justification: LEFT JOIN establishments -> inspections keeps establishments with zero inspections;
-- pre-aggregated violation counts prevent multiplying inspection scores across multiple violations.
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

-- Q6: Top 10 cuisines by average score (minimum 30 scored inspections)
-- Join Justification: INNER JOIN establishments & inspections so only scored inspections are averaged.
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

-- Q7: Most frequent violation codes and critical share
-- Join Justification: LEFT JOIN violations to violation_codes preserves code metadata even if unused.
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

-- Q8: Monthly inspection volume and average score trend
-- Join Justification: Single-table time-series aggregation using YYYY-MM prefix.
SELECT
    SUBSTR(inspection_date, 1, 7) AS year_month,
    COUNT(*) AS inspection_count,
    ROUND(AVG(score), 2) AS avg_score
FROM inspections
WHERE inspection_date IS NOT NULL AND score IS NOT NULL
GROUP BY SUBSTR(inspection_date, 1, 7)
ORDER BY year_month;

-- Q9: Yearly inspection performance & critical violation totals (FAN-OUT SAFE)
-- Join Justification: Pre-aggregated CTE per inspection_id joined to inspections.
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
-- ============================================================================
-- Analytical SQL Queries (Q10 - Q18): CTEs, Window Functions & Risk Insights
-- ============================================================================

-- Q10: Rank establishments within each borough by average score (min 3 inspections)
-- Join Justification: INNER JOIN keeps establishments with scored inspections; CTE isolates aggregates.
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

-- Q11: Latest inspection per establishment using ROW_NUMBER() window function
-- Join Justification: LEFT JOIN keeps all establishments; ROW_NUMBER picks most recent inspection.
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

-- Q12: Score change vs previous inspection per establishment using LAG()
-- Join Justification: INNER JOIN on scored inspections ordered chronologically per establishment.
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

-- Q13: Rolling 3-inspection moving average score per establishment
-- Join Justification: Single-table window frame over scored inspections ordered by date.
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

-- Q14: Borough average score vs citywide average (Window AVG over full partition)
-- Join Justification: INNER JOIN on scored inspections; window AVG computes citywide benchmark.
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

-- Q15: Percentage share of each cuisine's violations within its borough
-- Join Justification: Fan-out safe CTE counting violations per establishment before window sum.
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

-- Q16: Multi-outlet vs single-outlet establishments score comparison
-- Join Justification: INNER JOIN establishments & inspections on scored records.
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

-- Q17: Inspections with above-average violation counts (CTE + subquery filter)
-- Join Justification: Pre-aggregated violation count per inspection avoids row duplication.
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

-- Q18: Top repeat high-risk establishments (2+ inspections with critical violations)
-- Join Justification: Fan-out safe aggregation joining establishments -> inspections -> pre-agg violations.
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
