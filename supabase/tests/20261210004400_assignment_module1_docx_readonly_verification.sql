-- =============================================================================
-- READ-ONLY verification of 20261210004400 (Module 1 assignment, Word only). Changes nothing; safe on production.
-- Every boolean should be true; the md5 must equal staging's (same set-up, word for word).
-- =============================================================================
select
  exists (select 1 from private.assignments where id = 'm1-assignment' and module_id = 2
            and title = 'Foundations of Product Management' and total_marks = 4)                    as assignment_present,
  (select status from private.assignments where id = 'm1-assignment')                                 as status,
  (select file_rules -> 'types' = '["docx"]'::jsonb
          and file_rules ->> 'suggested_name' = 'NxtwaveAIPM_Assignment_1_<Your_Name>.docx'
          and file_rules ->> 'max_bytes' = '10485760'
     from private.assignments where id = 'm1-assignment')                                            as word_only_rules,
  (select instructions::text like '%Only Microsoft Word (.docx) files are accepted.%' and instructions::text not like '%in PDF format%'
     from private.assignments where id = 'm1-assignment')                                            as instructions_say_word,
  (select count(*) from private.assignment_checks where assignment_id = 'm1-assignment') = 10         as ten_checks,
  (select count(*) from private.assignment_rubric_levels where assignment_id = 'm1-assignment') = 5   as five_rubric_levels_unchanged,
  (select md5(a.task || a.instructions::text || a.template::text || a.file_rules::text || coalesce(a.evaluation_note, '')
              || (select string_agg(c.id || c.kind || c.settings::text || coalesce(c.message, ''), '|' order by c.position)
                    from private.assignment_checks c where c.assignment_id = a.id)
              || (select string_agg(r.marks::text || r.description, '|' order by r.position)
                    from private.assignment_rubric_levels r where r.assignment_id = a.id))
     from private.assignments a where a.id = 'm1-assignment')                                        as setup_md5,
  (select count(*) from private.assignment_samples where assignment_id = 'm1-assignment')             as samples_loaded,
  (select count(*) from private.submitted_assignments where assignment_id = 'm1-assignment')          as submissions;
