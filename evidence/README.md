# Evidence

Keep the screenshots and query outputs for `GroupName_CampusStore.pdf` here, in one folder per session.
The list of what to show is in `docs/05_evidence_checklist.md`.

## Runnable evidence SQL

- Session 1: `psql -U postgres -d campus_store -f evidence/session-1/01_session_1_evidence.sql`
- Session 2: `psql -U postgres -d campus_store -f evidence/session-2/01_session_2_evidence.sql`

The Session 2 file contains items 2.1-2.7 and 2.10. Analytical Q1-Q6 are in
`sql/06_analytics/business_questions.sql`; the before/after plan is in
`sql/06_analytics/02_q1_summary_table_plan.sql`.

The recovery drill is in `sql/08_ops/backup_and_restore.md` and
`sql/08_ops/restore_checklist.sql`.
