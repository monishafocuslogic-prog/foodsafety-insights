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
