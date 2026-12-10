-- =============================================================================
-- 20261210004600 — Module 1 assignment: students are no longer asked "an existing product or your own idea?"
-- =============================================================================
-- Run AFTER 20261210004500. Single transaction; re-runnable (changes nothing the second time).
--
-- WHY (decided 10 Dec 2026): the upload takes any answer without asking which kind of product the student chose.
--
-- WHAT IT CHANGES (data only, one row)
--   private.assignments 'm1-assignment': removes the key "asks_product_type" from file_rules. With it set, the Edge
--   Function "assignment-check" (version deployed before this change) refuses an upload that does not say the kind
--   of product. Nothing else in file_rules changes (Word only, 10 MB, suggested file name).
--
-- HOW THE SOURCES RULE BEHAVES NOW (Edge Function assignment-check, checks.ts): the kind of product is not known, so
--   "For an existing product, list at least two credible sources …" is shown as a note (not a warning); the marker
--   decides whether it applies. Wikipedia is still a warning for everyone. Nothing blocks a submission that did not
--   block before.
--
-- NOT CHANGED: status (draft / published), deadline, marks, marking scheme, samples, checks, uploads, submissions,
--   functions, policies. Uploads already recorded keep the kind of product they were sent with.
--
-- ROLLBACK: supabase/rollback/20261210004600_assignment_no_product_question.down.sql
-- VERIFY:   supabase/tests/20261210004600_assignment_no_product_question_readonly_verification.sql
-- =============================================================================

begin;

update private.assignments
   set file_rules = file_rules - 'asks_product_type', updated_at = now()
 where id = 'm1-assignment'
   and file_rules ? 'asks_product_type';

do $$
begin
  if exists (select 1 from private.assignments where id = 'm1-assignment' and file_rules ? 'asks_product_type') then
    raise exception 'm1-assignment still asks for the kind of product';
  end if;
  if exists (select 1 from private.assignments where id = 'm1-assignment'
              and (file_rules -> 'types' is distinct from '["docx"]'::jsonb or (file_rules ->> 'max_bytes') is null)) then
    raise exception 'm1-assignment file rules changed unexpectedly';
  end if;
end $$;

commit;
