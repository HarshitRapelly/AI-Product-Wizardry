-- =============================================================================
-- READ-ONLY verification of 20261210004200 (Module 1 assignment). Changes nothing; safe on production.
-- Every boolean should be true; the md5 must equal staging's (same set-up, word for word).
-- If the read-only role may not read the private schema, run it in the SQL Editor (it only reads).
-- =============================================================================
select
  exists (select 1 from private.assignments where id = 'm1-assignment' and module_id = 2
            and title = 'Foundations of Product Management' and total_marks = 4)                    as assignment_present,
  (select status from private.assignments where id = 'm1-assignment')                                 as status,
  (select count(*) from private.assignment_checks where assignment_id = 'm1-assignment') = 10         as ten_checks,
  (select count(*) from private.assignment_rubric_levels where assignment_id = 'm1-assignment') = 5   as five_rubric_levels,
  (select md5(a.task || a.instructions::text || a.template::text || a.file_rules::text || coalesce(a.evaluation_note, '')
              || (select string_agg(c.id || c.kind || c.settings::text || coalesce(c.message, ''), '|' order by c.position)
                    from private.assignment_checks c where c.assignment_id = a.id)
              || (select string_agg(r.marks::text || r.description, '|' order by r.position)
                    from private.assignment_rubric_levels r where r.assignment_id = a.id))
     from private.assignments a where a.id = 'm1-assignment')                                        as setup_md5,
  (select count(*) from private.assignment_samples where assignment_id = 'm1-assignment')             as samples_loaded,
  (select count(*) from private.submitted_assignments where assignment_id = 'm1-assignment')          as submissions;
