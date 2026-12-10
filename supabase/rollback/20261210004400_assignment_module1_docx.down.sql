-- =============================================================================
-- ROLLBACK 20261210004400 — Module 1 back to the PDF set-up of 20261210004200
-- =============================================================================
-- Re-applies the set-up of 20261210004200 word for word (PDF file rules and the original "Submission format"
-- instruction). Use together with the rollback of 20261210004300. Submissions, uploads, extensions and sample
-- answers are untouched.
-- =============================================================================
begin;

do $$
begin
  if to_regclass('private.assignments') is null then
    raise exception '20261210004100 (assignments core) must be applied first';
  end if;
end $$;

insert into private.assignments
  (id, module_id, title, task, instructions, template, file_rules, total_marks, evaluation_note, status, updated_at)
values (
  'm1-assignment',
  2,
  'Foundations of Product Management',
  'Pick any digital product of your choice, or your own idea, and divide it into its potential product life cycle stages. For each stage, explain how an engineer would think about it and how a PM would think about it.',
  '[{"type":"bullets","items":[{"label":"Template","text":"Use the template given below to fill in your answer."},{"label":"Submission format","text":"Individual submission, 1–2 pages, in PDF format. Name your file as follows: NxtwaveAIPM_Assignment_1_<Your_Name>.pdf"},{"label":"Product selection","text":"Choose an existing product or a clearly defined product idea. If you select an existing product, support your analysis with at least two credible sources, such as company reports, research studies, podcasts, or news articles. Wikipedia is not permitted."},{"label":"Writing guidelines","text":"Write in your own words. Keep your answers concise, specific, and relevant. Prioritize clarity over length."},{"label":"Peer discussion","text":"This assignment will be followed by an online peer discussion, during which you will be expected to present and discuss your views on the topic."}]}]'::jsonb,
  '{"fields":[{"key":"product_name","label":"Product Name"},{"key":"product_detail","label":"Product detail"}],"table":{"columns":[{"key":"stage","label":"Stages of product development life cycle"},{"key":"happening","label":"What’s happening?"},{"key":"engineer","label":"Engineer thinks"},{"key":"pm","label":"Product manager thinks"}],"empty_rows":6},"references":{"label":"References for the existing products (if chosen):","match":"References"},"download":"/assignments/foundations-of-product-management-template.docx"}'::jsonb,
  '{"types":["pdf"],"max_bytes":10485760,"suggested_name":"NxtwaveAIPM_Assignment_1_<Your_Name>.pdf","name_pattern":"^NxtwaveAIPM_Assignment_1_.+\\.pdf$","asks_product_type":true}'::jsonb,
  4,
  'Prioritize understanding of product life cycle stages, clarity in differentiating engineering and PM responsibilities, logical reasoning, and independent thinking over presentation aesthetics or lengthy explanations.',
  'published',
  now())
on conflict (id) do update
  set module_id = excluded.module_id, title = excluded.title, task = excluded.task,
      instructions = excluded.instructions, template = excluded.template, file_rules = excluded.file_rules,
      total_marks = excluded.total_marks, evaluation_note = excluded.evaluation_note,
      updated_at = now();  -- status deliberately untouched: publishing is a separate admin action (20261210004500)

delete from private.assignment_checks where assignment_id = 'm1-assignment';
insert into private.assignment_checks (assignment_id, id, position, kind, title, settings, message) values
  ('m1-assignment', 'product_name', 1, 'field_filled', 'Product Name filled in', '{"field":"product_name"}'::jsonb, 'We couldn''t find your product''s name after “Product Name:”.'),
  ('m1-assignment', 'product_detail', 2, 'field_filled', 'Product detail filled in', '{"field":"product_detail"}'::jsonb, 'We couldn''t find a description after “Product detail:”.'),
  ('m1-assignment', 'table', 3, 'table_headings', 'Template table with its four columns', '{}'::jsonb, 'We couldn''t find the template table with its four column headings (Stages of product development life cycle · What’s happening? · Engineer thinks · Product manager thinks).'),
  ('m1-assignment', 'stage_rows', 4, 'table_rows_min', 'At least one stage filled in', '{"min":1}'::jsonb, 'We couldn''t find any stage written in the table.'),
  ('m1-assignment', 'columns_filled', 5, 'table_columns_filled', 'Every column has an answer', '{}'::jsonb, null),
  ('m1-assignment', 'eng_vs_pm', 6, 'columns_differ', 'Engineer and PM views differ', '{"a":"engineer","b":"pm"}'::jsonb, 'The engineer and product manager views read almost the same. The task asks how each of them thinks.'),
  ('m1-assignment', 'sources', 7, 'references_min', 'Two credible sources for an existing product', '{"min":2,"when":"existing"}'::jsonb, 'For an existing product, list at least two credible sources (company reports, research studies, podcasts or news articles) under “References”.'),
  ('m1-assignment', 'no_wikipedia', 8, 'forbidden_source', 'No Wikipedia', '{"pattern":"wikipedia","name":"Wikipedia"}'::jsonb, 'Wikipedia is not permitted as a source.'),
  ('m1-assignment', 'images', 9, 'images_ignored', 'Images', '{}'::jsonb, 'Your file contains images. Only the typed text is evaluated.'),
  ('m1-assignment', 'file_name', 10, 'file_name', 'Suggested file name', '{}'::jsonb, 'Tip: name your file NxtwaveAIPM_Assignment_1_<Your_Name>.pdf. Any name is accepted.');

delete from private.assignment_rubric_levels where assignment_id = 'm1-assignment';
insert into private.assignment_rubric_levels (assignment_id, criterion, marks, description, position) values
  ('m1-assignment', 'Assignment submission', 0, 'Assignment not submitted or submission is completely irrelevant to the task.', 1),
  ('m1-assignment', 'Assignment submission', 1, 'Product is identified, but life cycle stages are missing or incorrectly defined. Limited understanding of engineering and PM perspectives.', 2),
  ('m1-assignment', 'Assignment submission', 2, 'Product life cycle stages are identified, but explanations are vague or incomplete. Engineering and PM perspectives are not clearly differentiated.', 3),
  ('m1-assignment', 'Assignment submission', 3, 'Product life cycle stages are logically defined, with relevant engineering and PM perspectives for each stage, but minor gaps in reasoning or clarity remain.', 4),
  ('m1-assignment', 'Assignment submission', 4, 'Clearly and logically maps the product across its life cycle stages, accurately distinguishes engineering and PM perspectives at each stage, and demonstrates strong understanding of technical execution versus product strategy and customer value.', 5);

do $$
begin
  if (select count(*) from private.assignment_checks where assignment_id = 'm1-assignment') <> 10
     or (select count(*) from private.assignment_rubric_levels where assignment_id = 'm1-assignment') <> 5
     or not exists (select 1 from private.assignments where id = 'm1-assignment' and module_id = 2) then
    raise exception 'Module 1 assignment was not loaded completely';
  end if;
end $$;

commit;
