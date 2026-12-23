-- =============================================================================
-- 20261223006900 — Module 1 assignment: first table heading "Stages of product life cycle"
-- =============================================================================
-- Run AFTER 20261219006800. Single transaction; re-runnable.
--
-- The answer template's first column heading changes from "Stages of product development life cycle" to
-- "Stages of product life cycle": in the "View assignment" pop-up (private.assignments.template) and in the
-- table_headings check message. The old wording is kept as an alias, so the upload check (Edge Function
-- assignment-check, which must be deployed with the alias support) still finds the table in files made from the
-- old Word template. The Word template itself (public/assignments/…-template.docx) is part of the website.
--
-- Nothing else changes: submissions, uploads, check results, AI marks and marking guidance are untouched.
--
-- ROLLBACK: supabase/rollback/20261223006900_m1_table_heading.down.sql
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from private.assignments a
                  where a.id = 'm1-assignment'
                    and exists (select 1 from jsonb_array_elements(a.template -> 'table' -> 'columns') c
                                 where c ->> 'key' = 'stage'
                                   and c ->> 'label' in ('Stages of product development life cycle', 'Stages of product life cycle'))) then
    raise exception 'm1-assignment or its "stage" column not found as expected';
  end if;
end $$;

update private.assignments a
   set template = jsonb_set(a.template, '{table,columns}',
         (select jsonb_agg(case when t.c ->> 'key' = 'stage'
                                then jsonb_build_object('key', 'stage', 'label', 'Stages of product life cycle',
                                                        'aliases', jsonb_build_array('Stages of product development life cycle'))
                                else t.c end order by t.ord)
            from jsonb_array_elements(a.template -> 'table' -> 'columns') with ordinality t(c, ord))),
       updated_at = now()
 where a.id = 'm1-assignment'
   and a.template -> 'table' -> 'columns' @> '[{"key": "stage", "label": "Stages of product development life cycle"}]'::jsonb;

update private.assignment_checks
   set message = replace(message, 'Stages of product development life cycle', 'Stages of product life cycle')
 where assignment_id = 'm1-assignment' and id = 'table' and message like '%Stages of product development life cycle%';

do $$
declare
  v jsonb := (select template -> 'table' -> 'columns' from private.assignments where id = 'm1-assignment');
begin
  if (select string_agg(c ->> 'label', ' | ' order by o) from jsonb_array_elements(v) with ordinality x(c, o))
     <> 'Stages of product life cycle | What’s happening? | Engineer thinks | Product manager thinks' then
    raise exception 'self-check: column labels %', v;
  end if;
  if not v @> '[{"key": "stage", "aliases": ["Stages of product development life cycle"]}]'::jsonb then
    raise exception 'self-check: alias missing';
  end if;
  if exists (select 1 from private.assignment_checks where assignment_id = 'm1-assignment' and message like '%development life cycle%') then
    raise exception 'self-check: check message still has the old heading';
  end if;
end $$;

commit;
