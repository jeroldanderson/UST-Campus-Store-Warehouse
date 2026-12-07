-- SESSION 1, task 5: Build the shared college, program, and student dimensions
\set ON_ERROR_STOP on

BEGIN;

INSERT INTO shared.dim_college (college_code, college_name) VALUES
    ('CCS', 'College of Computer Studies'),
    ('CoE', 'College of Engineering'),
    ('CBA', 'College of Business Administration'),
    ('CAL', 'College of Arts and Letters'),
    ('CoS', 'College of Science')
ON CONFLICT (college_code) DO UPDATE
SET college_name = EXCLUDED.college_name;

DO $$
BEGIN
    IF (SELECT count(*) FROM shared.dim_college) <> 5 THEN
        RAISE EXCEPTION 'shared.dim_college must contain exactly the five class colleges';
    END IF;

    IF EXISTS (
        SELECT program_code
        FROM int.int_students_clean
        GROUP BY program_code
        HAVING count(DISTINCT college_code) > 1
    ) THEN
        RAISE EXCEPTION 'A cleaned program_code maps to more than one college';
    END IF;
END
$$;

INSERT INTO shared.dim_program (program_code, college_key)
SELECT DISTINCT s.program_code, c.college_key
FROM int.int_students_clean s
JOIN shared.dim_college c ON c.college_code = s.college_code
ON CONFLICT (program_code) DO UPDATE
SET college_key = EXCLUDED.college_key;

INSERT INTO shared.dim_student
    (student_id, full_name, program_key, year_level, valid_from, valid_to, is_current)
SELECT s.student_id, s.full_name, p.program_key, s.year_level,
       DATE '1900-01-01', DATE '9999-12-31', true
FROM int.int_students_clean s
JOIN shared.dim_program p ON p.program_code = s.program_code
ON CONFLICT (student_id, valid_from) DO UPDATE
SET full_name = EXCLUDED.full_name,
    program_key = EXCLUDED.program_key,
    year_level = EXCLUDED.year_level,
    valid_to = EXCLUDED.valid_to,
    is_current = EXCLUDED.is_current;

COMMIT;

SELECT 'shared.dim_college' AS dimension, count(*) AS rows FROM shared.dim_college
UNION ALL
SELECT 'shared.dim_program', count(*) FROM shared.dim_program
UNION ALL
SELECT 'shared.dim_student', count(*) FROM shared.dim_student
UNION ALL
SELECT 'shared.dim_term', count(*) FROM shared.dim_term
ORDER BY dimension;

\echo 'Sample rows: shared.dim_college'
SELECT * FROM shared.dim_college ORDER BY college_key LIMIT 5;
\echo 'Sample rows: shared.dim_program'
SELECT p.program_key, p.program_code, c.college_code, c.college_name
FROM shared.dim_program p
JOIN shared.dim_college c USING (college_key)
ORDER BY p.program_code
LIMIT 5;
\echo 'Sample rows: shared.dim_student'
SELECT s.student_key, s.student_id, s.full_name, p.program_code,
       c.college_code, s.year_level, s.valid_from, s.valid_to, s.is_current
FROM shared.dim_student s
LEFT JOIN shared.dim_program p USING (program_key)
LEFT JOIN shared.dim_college c USING (college_key)
ORDER BY s.student_id
LIMIT 5;

SELECT count(*) AS student_buyers_not_in_student_table
FROM mart.dim_customer c
WHERE c.customer_type = 'STUDENT'
  AND NOT EXISTS (
      SELECT 1
      FROM shared.dim_student s
      WHERE s.student_id = c.student_id
        AND s.is_current
  );

\echo 'These registered student buyers are valid; the enrollment extract is not a complete customer registry.'
SELECT c.customer_id, c.student_id
FROM mart.dim_customer c
WHERE c.customer_type = 'STUDENT'
  AND NOT EXISTS (
      SELECT 1
      FROM shared.dim_student s
      WHERE s.student_id = c.student_id
        AND s.is_current
  )
ORDER BY c.customer_id
LIMIT 10;

SELECT count(*) AS terms_without_term_dimension_match
FROM src.academic_calendar c
WHERE NOT EXISTS (
    SELECT 1 FROM shared.dim_term t
    WHERE t.term_code = c.term_code
      AND t.term_key = replace(c.term_code, '-', '')::integer
);
