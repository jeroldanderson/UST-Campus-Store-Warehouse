-- SESSION 1, task 5: Clean the enrollment extracts
-- Apply only documented formatting rules; reject invalid or conflicting identities.
\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS int;
CREATE SCHEMA IF NOT EXISTS rej;
CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS rej.rejected_rows (
    reject_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    source_table text NOT NULL,
    row_data jsonb NOT NULL,
    reason text NOT NULL,
    rejected_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS int.int_students_clean (
    student_id text PRIMARY KEY,
    full_name text NOT NULL,
    program_code text NOT NULL,
    college_code text NOT NULL,
    year_level smallint NOT NULL CHECK (year_level BETWEEN 1 AND 4),
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS int.int_courses_clean (
    course_code text PRIMARY KEY,
    course_title text NOT NULL,
    units smallint NOT NULL CHECK (units > 0),
    college_code text NOT NULL,
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS int.int_enrollments_clean (
    enrollment_id text PRIMARY KEY,
    student_id text NOT NULL,
    course_code text NOT NULL,
    term_code text NOT NULL,
    enrollment_date date NOT NULL,
    status text NOT NULL CHECK (status IN ('ENROLLED', 'DROPPED', 'COMPLETED')),
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS audit.enrollment_duplicate_removals (
    removal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    source_table text NOT NULL,
    source_key text,
    removal_reason text NOT NULL,
    row_data jsonb NOT NULL,
    removed_at timestamptz NOT NULL DEFAULT now()
);

TRUNCATE TABLE int.int_students_clean, int.int_courses_clean, int.int_enrollments_clean;
DELETE FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
  AND source_table IN ('src.enroll_students', 'src.enroll_courses', 'src.enroll_enrollments');
DELETE FROM audit.enrollment_duplicate_removals
WHERE batch_name = 'session_1_initial';

CREATE TEMP TABLE college_aliases (
    normalized_name text PRIMARY KEY,
    college_code text NOT NULL
) ON COMMIT DROP;

INSERT INTO college_aliases (normalized_name, college_code) VALUES
    ('CCS', 'CCS'),
    ('COLLEGEOFCOMPUTERSTUDIES', 'CCS'),
    ('COLLOFCOMPUTERSTUDIES', 'CCS'),
    ('COE', 'CoE'),
    ('COLLEGEOFENGINEERING', 'CoE'),
    ('COLLOFENGINEERING', 'CoE'),
    ('CBA', 'CBA'),
    ('COLLEGEOFBUSINESSADMINISTRATION', 'CBA'),
    ('COLLEGEOFBUSINESSADMIN', 'CBA'),
    ('CAL', 'CAL'),
    ('COLLEGEOFARTSLETTERS', 'CAL'),
    ('COLLEGEOFARTSANDLETTERS', 'CAL'),
    ('COLLOFARTSLETTERS', 'CAL'),
    ('COLLOFARTSANDLETTERS', 'CAL'),
    ('COS', 'CoS'),
    ('COLLEGEOFSCIENCE', 'CoS'),
    ('COLLOFSCIENCE', 'CoS');

CREATE TEMP TABLE students_parsed ON COMMIT DROP AS
SELECT to_jsonb(s) AS source_row,
       upper(btrim(s.student_id)) AS clean_id,
       NULLIF(btrim(s.full_name), '') AS clean_name,
       upper(btrim(s.program_code)) AS clean_program,
       a.college_code AS clean_college,
       CASE WHEN btrim(s.year_level) ~ '^[1-4]$' THEN btrim(s.year_level)::smallint END AS clean_year_level,
       concat_ws('; ',
           CASE WHEN upper(btrim(s.student_id)) IS NULL
                   OR upper(btrim(s.student_id)) !~ '^S[0-9]{7}$'
                THEN 'student_id is not S plus seven digits' END,
           CASE WHEN NULLIF(btrim(s.full_name), '') IS NULL THEN 'full_name is blank' END,
           CASE WHEN NULLIF(btrim(s.program_code), '') IS NULL THEN 'program_code is blank' END,
           CASE WHEN a.college_code IS NULL THEN 'college is blank or not one of the five class colleges' END,
           CASE WHEN btrim(s.year_level) IS NULL OR btrim(s.year_level) !~ '^[1-4]$'
                THEN 'year_level is not an integer from 1 to 4' END
       ) AS reject_reason
FROM stg.stg_enroll_students s
LEFT JOIN college_aliases a
  ON a.normalized_name = regexp_replace(upper(btrim(s.college)), '[^A-Z]', '', 'g');

CREATE TEMP TABLE students_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_id,
           count(DISTINCT jsonb_build_array(
               clean_name, clean_program, clean_college, clean_year_level
           )::text) AS version_count
    FROM students_parsed
    GROUP BY clean_id
)
SELECT s.*,
       v.version_count,
       row_number() OVER (PARTITION BY s.clean_id ORDER BY s.source_row::text) AS duplicate_rank
FROM students_parsed s
JOIN version_counts v ON v.clean_id IS NOT DISTINCT FROM s.clean_id;

CREATE TEMP TABLE courses_parsed ON COMMIT DROP AS
SELECT to_jsonb(c) AS source_row,
       upper(btrim(c.course_code)) AS clean_code,
       NULLIF(btrim(c.course_title), '') AS clean_title,
       CASE
           WHEN btrim(c.units) ~ '^[0-9]+(\.0+)?$'
            AND btrim(c.units)::numeric BETWEEN 1 AND 32767
            AND btrim(c.units)::numeric = trunc(btrim(c.units)::numeric)
           THEN btrim(c.units)::numeric::smallint
       END AS clean_units,
       a.college_code AS clean_college,
       concat_ws('; ',
           CASE WHEN NULLIF(btrim(c.course_code), '') IS NULL THEN 'course_code is blank' END,
           CASE WHEN NULLIF(btrim(c.course_title), '') IS NULL THEN 'course_title is blank' END,
           CASE WHEN CASE
                        WHEN btrim(c.units) ~ '^[0-9]+(\.0+)?$'
                         AND btrim(c.units)::numeric BETWEEN 1 AND 32767
                         AND btrim(c.units)::numeric = trunc(btrim(c.units)::numeric)
                        THEN btrim(c.units)::numeric::smallint
                    END IS NULL
                THEN 'units is not a positive whole number in range' END,
           CASE WHEN a.college_code IS NULL THEN 'college is blank or not one of the five class colleges' END
       ) AS reject_reason
FROM stg.stg_enroll_courses c
LEFT JOIN college_aliases a
  ON a.normalized_name = regexp_replace(upper(btrim(c.college)), '[^A-Z]', '', 'g');

CREATE TEMP TABLE courses_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_code,
           count(DISTINCT jsonb_build_array(
               clean_title, clean_units, clean_college
           )::text) AS version_count
    FROM courses_parsed
    GROUP BY clean_code
)
SELECT c.*,
       v.version_count,
       row_number() OVER (PARTITION BY c.clean_code ORDER BY c.source_row::text) AS duplicate_rank
FROM courses_parsed c
JOIN version_counts v ON v.clean_code IS NOT DISTINCT FROM c.clean_code;

CREATE TEMP TABLE enrollments_parsed ON COMMIT DROP AS
SELECT to_jsonb(e) AS source_row,
       NULLIF(btrim(e.enrollment_id), '') AS clean_id,
       upper(btrim(e.student_id)) AS clean_student_id,
       upper(btrim(e.course_code)) AS clean_course_code,
       CASE upper(btrim(e.academic_term))
           WHEN '2025-1' THEN '2025-1'
           WHEN '2025-2' THEN '2025-2'
           WHEN '2025-3' THEN '2025-3'
           WHEN '1ST SEMESTER 2025-2026' THEN '2025-1'
           WHEN '2025-2026 1ST SEM' THEN '2025-1'
           WHEN 'AY2025-26 S1' THEN '2025-1'
           WHEN '2ND SEMESTER 2025-2026' THEN '2025-2'
           WHEN '2025-2026 2ND SEM' THEN '2025-2'
           WHEN 'AY2025-26 S2' THEN '2025-2'
       END AS clean_term_code,
       CASE
           WHEN btrim(e.enrollment_date) ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
            AND pg_input_is_valid(btrim(e.enrollment_date), 'date')
           THEN btrim(e.enrollment_date)::date
           WHEN btrim(e.enrollment_date) ~ '^[0-9]{2}-[A-Za-z]{3}-[0-9]{4}$'
            AND upper(substr(btrim(e.enrollment_date), 4, 3)) IN
                ('JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC')
            AND pg_input_is_valid(
                substr(btrim(e.enrollment_date), 8, 4) || '-' ||
                CASE upper(substr(btrim(e.enrollment_date), 4, 3))
                    WHEN 'JAN' THEN '01' WHEN 'FEB' THEN '02' WHEN 'MAR' THEN '03'
                    WHEN 'APR' THEN '04' WHEN 'MAY' THEN '05' WHEN 'JUN' THEN '06'
                    WHEN 'JUL' THEN '07' WHEN 'AUG' THEN '08' WHEN 'SEP' THEN '09'
                    WHEN 'OCT' THEN '10' WHEN 'NOV' THEN '11' WHEN 'DEC' THEN '12'
                END || '-' || substr(btrim(e.enrollment_date), 1, 2),
                'date'
            )
           THEN (
                substr(btrim(e.enrollment_date), 8, 4) || '-' ||
                CASE upper(substr(btrim(e.enrollment_date), 4, 3))
                    WHEN 'JAN' THEN '01' WHEN 'FEB' THEN '02' WHEN 'MAR' THEN '03'
                    WHEN 'APR' THEN '04' WHEN 'MAY' THEN '05' WHEN 'JUN' THEN '06'
                    WHEN 'JUL' THEN '07' WHEN 'AUG' THEN '08' WHEN 'SEP' THEN '09'
                    WHEN 'OCT' THEN '10' WHEN 'NOV' THEN '11' WHEN 'DEC' THEN '12'
                END || '-' || substr(btrim(e.enrollment_date), 1, 2)
           )::date
           WHEN btrim(e.enrollment_date) ~ '^[0-9]{2}/[0-9]{2}/[0-9]{4}$'
            AND pg_input_is_valid(
                substr(btrim(e.enrollment_date), 7, 4) || '-' ||
                substr(btrim(e.enrollment_date), 1, 2) || '-' ||
                substr(btrim(e.enrollment_date), 4, 2),
                'date'
            )
           THEN (
                substr(btrim(e.enrollment_date), 7, 4) || '-' ||
                substr(btrim(e.enrollment_date), 1, 2) || '-' ||
                substr(btrim(e.enrollment_date), 4, 2)
           )::date
       END AS clean_enrollment_date,
       CASE upper(btrim(e.status))
           WHEN 'ENROLLED' THEN 'ENROLLED'
           WHEN 'DROPPED' THEN 'DROPPED'
           WHEN 'DRP' THEN 'DROPPED'
           WHEN 'COMPLETED' THEN 'COMPLETED'
           WHEN 'COMPLEATED' THEN 'COMPLETED'
       END AS clean_status
FROM stg.stg_enroll_enrollments e;

CREATE TEMP TABLE enrollments_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_id,
           count(DISTINCT jsonb_build_array(
               clean_student_id, clean_course_code, clean_term_code,
               clean_enrollment_date, clean_status
           )::text) AS version_count
    FROM enrollments_parsed
    GROUP BY clean_id
)
SELECT e.*,
       v.version_count,
       row_number() OVER (PARTITION BY e.clean_id ORDER BY e.source_row::text) AS duplicate_rank
FROM enrollments_parsed e
JOIN version_counts v ON v.clean_id IS NOT DISTINCT FROM e.clean_id;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.enroll_students', source_row,
       concat_ws('; ', NULLIF(reject_reason, ''),
           CASE WHEN version_count > 1 THEN 'conflicting rows share normalized student_id' END)
FROM students_ranked
WHERE reject_reason <> '' OR version_count > 1;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.enroll_courses', source_row,
       concat_ws('; ', NULLIF(reject_reason, ''),
           CASE WHEN version_count > 1 THEN 'conflicting rows share normalized course_code' END)
FROM courses_ranked
WHERE reject_reason <> '' OR version_count > 1;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.enroll_enrollments', source_row,
       concat_ws('; ',
           CASE WHEN clean_id IS NULL THEN 'enrollment_id is blank' END,
           CASE WHEN clean_student_id IS NULL OR clean_student_id !~ '^S[0-9]{7}$'
                THEN 'student_id is not S plus seven digits' END,
           CASE WHEN clean_student_id IS NOT NULL AND NOT EXISTS (
               SELECT 1 FROM students_ranked s
               WHERE s.clean_id = clean_student_id AND s.reject_reason = ''
                 AND s.version_count = 1 AND s.duplicate_rank = 1
           ) THEN 'student_id has no unambiguous cleaned student record' END,
           CASE WHEN clean_course_code IS NULL OR clean_course_code = ''
                THEN 'course_code is blank' END,
           CASE WHEN clean_course_code IS NOT NULL AND NOT EXISTS (
               SELECT 1 FROM courses_ranked c
               WHERE c.clean_code = clean_course_code AND c.reject_reason = ''
                 AND c.version_count = 1 AND c.duplicate_rank = 1
           ) THEN 'course_code has no unambiguous cleaned course record' END,
           CASE WHEN clean_term_code IS NULL THEN 'academic_term is missing or unsupported' END,
           CASE WHEN clean_term_code IS NOT NULL AND NOT EXISTS (
               SELECT 1 FROM src.academic_calendar t WHERE t.term_code = clean_term_code
           ) THEN 'academic_term does not match the academic calendar' END,
           CASE WHEN clean_enrollment_date IS NULL
                THEN 'enrollment_date is missing, invalid, or unsupported' END,
           CASE WHEN clean_status IS NULL THEN 'status is not a recognized enrollment status' END,
           CASE WHEN version_count > 1 THEN 'conflicting rows share enrollment_id' END
       )
FROM enrollments_ranked
WHERE clean_id IS NULL
   OR clean_student_id IS NULL OR clean_student_id !~ '^S[0-9]{7}$'
   OR NOT EXISTS (
       SELECT 1 FROM students_ranked s
       WHERE s.clean_id = clean_student_id AND s.reject_reason = ''
         AND s.version_count = 1 AND s.duplicate_rank = 1
   )
   OR clean_course_code IS NULL OR clean_course_code = ''
   OR NOT EXISTS (
       SELECT 1 FROM courses_ranked c
       WHERE c.clean_code = clean_course_code AND c.reject_reason = ''
         AND c.version_count = 1 AND c.duplicate_rank = 1
   )
   OR clean_term_code IS NULL
   OR NOT EXISTS (
       SELECT 1 FROM src.academic_calendar t WHERE t.term_code = clean_term_code
   )
   OR clean_enrollment_date IS NULL
   OR clean_status IS NULL
   OR version_count > 1;

INSERT INTO audit.enrollment_duplicate_removals
    (batch_name, source_table, source_key, removal_reason, row_data)
SELECT 'session_1_initial', 'src.enroll_students', clean_id,
       'identical after safe normalization', source_row
FROM students_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank > 1
UNION ALL
SELECT 'session_1_initial', 'src.enroll_courses', clean_code,
       'identical after safe normalization', source_row
FROM courses_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank > 1
UNION ALL
SELECT 'session_1_initial', 'src.enroll_enrollments', clean_id,
       'identical after safe normalization', source_row
FROM enrollments_ranked
WHERE clean_id IS NOT NULL AND version_count = 1 AND duplicate_rank > 1
  AND clean_student_id IS NOT NULL
  AND EXISTS (
      SELECT 1 FROM students_ranked s
      WHERE s.clean_id = clean_student_id AND s.reject_reason = ''
        AND s.version_count = 1 AND s.duplicate_rank = 1
  )
  AND EXISTS (
      SELECT 1 FROM courses_ranked c
      WHERE c.clean_code = clean_course_code AND c.reject_reason = ''
        AND c.version_count = 1 AND c.duplicate_rank = 1
  )
  AND clean_term_code IS NOT NULL
  AND EXISTS (SELECT 1 FROM src.academic_calendar t WHERE t.term_code = clean_term_code)
  AND clean_enrollment_date IS NOT NULL AND clean_status IS NOT NULL;

INSERT INTO int.int_students_clean
    (student_id, full_name, program_code, college_code, year_level, source_row)
SELECT clean_id, clean_name, clean_program, clean_college, clean_year_level, source_row
FROM students_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank = 1;

INSERT INTO int.int_courses_clean
    (course_code, course_title, units, college_code, source_row)
SELECT clean_code, clean_title, clean_units, clean_college, source_row
FROM courses_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank = 1;

INSERT INTO int.int_enrollments_clean
    (enrollment_id, student_id, course_code, term_code, enrollment_date, status, source_row)
SELECT clean_id, clean_student_id, clean_course_code, clean_term_code,
       clean_enrollment_date, clean_status, source_row
FROM enrollments_ranked
WHERE clean_id IS NOT NULL
  AND clean_student_id IS NOT NULL AND clean_student_id ~ '^S[0-9]{7}$'
  AND EXISTS (
      SELECT 1 FROM students_ranked s
      WHERE s.clean_id = clean_student_id AND s.reject_reason = ''
        AND s.version_count = 1 AND s.duplicate_rank = 1
  )
  AND EXISTS (
      SELECT 1 FROM courses_ranked c
      WHERE c.clean_code = clean_course_code AND c.reject_reason = ''
        AND c.version_count = 1 AND c.duplicate_rank = 1
  )
  AND clean_term_code IS NOT NULL
  AND EXISTS (SELECT 1 FROM src.academic_calendar t WHERE t.term_code = clean_term_code)
  AND clean_enrollment_date IS NOT NULL AND clean_status IS NOT NULL
  AND version_count = 1 AND duplicate_rank = 1;

COMMIT;

SELECT source_table, source_rows, removed_duplicates, rejected_rows, clean_rows,
       source_rows - removed_duplicates - rejected_rows - clean_rows AS reconciliation_difference
FROM (
    SELECT 'src.enroll_students' AS source_table,
           (SELECT count(*) FROM stg.stg_enroll_students) AS source_rows,
           (SELECT count(*) FROM audit.enrollment_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_students') AS removed_duplicates,
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_students') AS rejected_rows,
           (SELECT count(*) FROM int.int_students_clean) AS clean_rows
    UNION ALL
    SELECT 'src.enroll_courses',
           (SELECT count(*) FROM stg.stg_enroll_courses),
           (SELECT count(*) FROM audit.enrollment_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_courses'),
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_courses'),
           (SELECT count(*) FROM int.int_courses_clean)
    UNION ALL
    SELECT 'src.enroll_enrollments',
           (SELECT count(*) FROM stg.stg_enroll_enrollments),
           (SELECT count(*) FROM audit.enrollment_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_enrollments'),
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.enroll_enrollments'),
           (SELECT count(*) FROM int.int_enrollments_clean)
) AS enrollment_totals
ORDER BY source_table;

SELECT source_table, removal_reason, count(*) AS rows_removed
FROM audit.enrollment_duplicate_removals
WHERE batch_name = 'session_1_initial'
GROUP BY source_table, removal_reason
ORDER BY source_table;

SELECT source_table, reason, count(*) AS rejected_rows
FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
  AND source_table IN ('src.enroll_students', 'src.enroll_courses', 'src.enroll_enrollments')
GROUP BY source_table, reason
ORDER BY source_table, reason;
