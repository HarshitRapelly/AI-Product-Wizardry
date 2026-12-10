-- =============================================================================
-- READ-ONLY verification of 20261210004600 (Module 1 no longer asks which kind of product). Changes nothing; safe on
-- production. Expected after the migration: asks_product_type = false, file_rules_md5 the same on staging and
-- production, m1_status unchanged (draft until an admin publishes it).
-- =============================================================================
select
  (select file_rules ? 'asks_product_type' from private.assignments where id = 'm1-assignment')     as asks_product_type,
  (select file_rules -> 'types' = '["docx"]'::jsonb from private.assignments where id = 'm1-assignment') as word_only,
  (select (file_rules ->> 'max_bytes')::bigint from private.assignments where id = 'm1-assignment')  as max_bytes,
  (select md5(file_rules::text) from private.assignments where id = 'm1-assignment')                as file_rules_md5,
  (select status from private.assignments where id = 'm1-assignment')                                as m1_status,
  (select count(*) from private.submitted_assignments where assignment_id = 'm1-assignment')         as m1_submissions;
