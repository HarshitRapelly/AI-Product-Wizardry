-- =============================================================================
-- 20261216005300_module1_topic2_reading — Module 1, Topic 2: reading material page
-- =============================================================================
-- One more Topic 2 lesson, after "Value migration" and its quiz (position 10, 20261216005100 + 5200) and before
-- Topic 3 (position 12, 20261216005400): a page with five external articles. Same kind of page as the Topic 1
-- reading material (20261207003400): no slides, no quiz, "Mark as completed" like the others, and lessons stay in
-- order, so Topic 3 opens after it.
-- Links open on their own website in a new tab (https only; checked again in the frontend).
-- All five articles were checked on 16 Dec 2026: HTTP 200, no redirect, free to read.
-- Re-runnable (upserted by id).
-- ROLLBACK: supabase/rollback/20261216005300_module1_topic2_reading.down.sql
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from public.course_subtopics
              where module_id = 2 and position = 11 and id <> 'm1-topic2-reading-material') then
    raise exception 'PRE-CHECK FAILED: another Module 1 subtopic already uses position 11';
  end if;
  if not exists (select 1 from public.course_subtopics where id = 'm1-value-migration' and module_id = 2 and topic_number = 2 and position = 10) then
    raise exception 'PRE-CHECK FAILED: Module 1 Topic 2 "Value migration" (20261216005100) is not in place';
  end if;
end $$;

insert into public.course_subtopics
  (id, module_id, topic_number, topic_title, position, title, summary, reading_minutes, body,
   acknowledgment_text, quiz_id, source_document_path, source_document_name, source_document_sha256)
values
  ('m1-topic2-reading-material', 2, 2, 'How Products Get Built', 11, 'Reading material',
   'Five articles on pricing, product and marketing strategy, the product life cycle, margins and product development. Read them before you start Topic 3.', 40,
   $aiwjson$[
     {"type": "paragraph", "runs": [{"t": "Before you start Topic 3, read these five articles. Each one opens on its own website in a new tab."}]},
     {"type": "links", "heading": "Articles to read", "items": [
       {"title": "Pricing and Its Role in the Marketing Mix", "url": "https://openstax.org/books/principles-marketing/pages/12-1-pricing-and-its-role-in-the-marketing-mix", "note": "OpenStax · Principles of Marketing, section 12.1"},
       {"title": "Product Strategy vs. Marketing Strategy", "url": "https://www.aha.io/blog/product-vs-marketing-strategy", "note": "Aha! blog"},
       {"title": "Product Life Cycle Management: The 4 Stages and How to Manage Them", "url": "https://www.prodpad.com/blog/product-life-cycle-management-stages/", "note": "ProdPad blog"},
       {"title": "Understanding the Difference Between Margin, Profit and Markup", "url": "https://anthill.co.uk/insights/understanding-the-difference-between-margin-profit-and-markup/", "note": "Anthill"},
       {"title": "The 7 Stages of Product Development: A Step-by-Step Guide", "url": "https://crossasyst.com/blog/new-product-development-process/", "note": "CrossAsyst blog"}
     ]}
   ]$aiwjson$::jsonb,
   'I have read all five articles in this reading material.', null, null, null, null)
on conflict (id) do update
  set module_id = excluded.module_id, topic_number = excluded.topic_number, topic_title = excluded.topic_title,
      position = excluded.position, title = excluded.title, summary = excluded.summary,
      reading_minutes = excluded.reading_minutes, body = excluded.body,
      acknowledgment_text = excluded.acknowledgment_text, quiz_id = excluded.quiz_id,
      source_document_path = excluded.source_document_path, source_document_name = excluded.source_document_name,
      source_document_sha256 = excluded.source_document_sha256;

-- Self-check: the page is Topic 2's sixth lesson with exactly the five https links, in order, and no quiz.
do $$
begin
  if not exists (
    select 1 from public.course_subtopics s
     where s.id = 'm1-topic2-reading-material' and s.module_id = 2 and s.topic_number = 2 and s.position = 11
       and s.topic_title = (select t.topic_title from public.course_subtopics t where t.id = 'm1-npd-lifecycle')
       and s.quiz_id is null
       and (select array_agg(i ->> 'url' order by k)
              from jsonb_array_elements(s.body) b, jsonb_array_elements(b -> 'items') with ordinality as x(i, k)
             where b ->> 'type' = 'links')
           = array['https://openstax.org/books/principles-marketing/pages/12-1-pricing-and-its-role-in-the-marketing-mix',
                   'https://www.aha.io/blog/product-vs-marketing-strategy',
                   'https://www.prodpad.com/blog/product-life-cycle-management-stages/',
                   'https://anthill.co.uk/insights/understanding-the-difference-between-margin-profit-and-markup/',
                   'https://crossasyst.com/blog/new-product-development-process/']) then
    raise exception 'SELF-CHECK FAILED: reading material page not as expected';
  end if;
  if (select count(*) from public.course_subtopics where module_id = 2 and topic_number = 2) <> 6 then
    raise exception 'SELF-CHECK FAILED: Module 1 Topic 2 should have 6 lessons';
  end if;
end $$;

commit;
