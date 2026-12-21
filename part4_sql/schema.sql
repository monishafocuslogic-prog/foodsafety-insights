-- FoodSafety Insights — Relational Schema (SQLite Dialect)
PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS violations;
DROP TABLE IF EXISTS inspections;
DROP TABLE IF EXISTS violation_codes;
DROP TABLE IF EXISTS establishments;

CREATE TABLE establishments (
    est_id          TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    borough         TEXT NOT NULL,
    cuisine         TEXT NOT NULL,
    permit_date     TEXT,                 -- ISO YYYY-MM-DD
    group_outlets   INTEGER DEFAULT 1 CHECK (group_outlets >= 1)
);

CREATE TABLE violation_codes (
    violation_code  TEXT PRIMARY KEY,
    description     TEXT NOT NULL,
    critical_flag   INTEGER NOT NULL CHECK (critical_flag IN (0, 1)),
    severity_level  TEXT
);

CREATE TABLE inspections (
    inspection_id   TEXT PRIMARY KEY,
    est_id          TEXT NOT NULL,
    inspection_date TEXT NOT NULL,        -- ISO YYYY-MM-DD
    inspection_type TEXT,
    score           REAL CHECK (score IS NULL OR score >= 0),
    grade           TEXT,
    FOREIGN KEY (est_id) REFERENCES establishments(est_id)
);

CREATE TABLE violations (
    violation_id    TEXT PRIMARY KEY,
    inspection_id   TEXT NOT NULL,
    violation_code  TEXT NOT NULL,
    critical_flag   INTEGER NOT NULL CHECK (critical_flag IN (0, 1)),
    comments        TEXT,
    FOREIGN KEY (inspection_id)  REFERENCES inspections(inspection_id),
    FOREIGN KEY (violation_code) REFERENCES violation_codes(violation_code)
);

CREATE INDEX idx_inspections_est_id ON inspections(est_id);
CREATE INDEX idx_inspections_date   ON inspections(inspection_date);
CREATE INDEX idx_violations_insp_id ON violations(inspection_id);
CREATE INDEX idx_violations_code    ON violations(violation_code);
