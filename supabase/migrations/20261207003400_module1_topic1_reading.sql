-- =============================================================================
-- 20261207003400_module1_topic1_reading — Module 1, Topic 1: reading material page
-- =============================================================================
-- One more Topic 1 lesson, after "Mindset of a PM" (position 4) and before Topic 2 (positions 6+,
-- 20261207003500): a page with two external articles. It is an ordinary lesson: no slides, no quiz,
-- "Mark as completed" like the others, and lessons stay in order, so Topic 2 opens after it.
-- Links open on their own website in a new tab (https only; checked again in the frontend).
-- Both articles were checked on 7 Dec 2026: free to read, no login, no redirect.
-- Re-runnable (upserted by id).
-- ROLLBACK: supabase/rollback/20261207003400_module1_topic1_reading.down.sql
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from public.course_subtopics
              where module_id = 2 and position = 5 and id <> 'm1-topic1-reading-material') then
    raise exception 'PRE-CHECK FAILED: another Module 1 subtopic already uses position 5';
  end if;
  if not exists (select 1 from public.course_subtopics where id = 'm1-mindset-of-a-pm' and module_id = 2 and topic_number = 1 and position = 4) then
    raise exception 'PRE-CHECK FAILED: Module 1 Topic 1 (20261125001700) is not in place';
  end if;
end $$;

insert into public.course_subtopics
  (id, module_id, topic_number, topic_title, position, title, summary, reading_minutes, body,
   acknowledgment_text, quiz_id, source_document_path, source_document_name, source_document_sha256)
values
  ('m1-topic1-reading-material', 2, 1, 'The Product & the PM', 5, 'Reading material',
   'Two articles on what a product is. Read them before you start Topic 2.', 15,
   $aiwjson$[
     {"type": "paragraph", "runs": [{"t": "Before you start Topic 2, read these two articles on what a product is. Each one opens on its own website in a new tab."}]},
     {"type": "links", "heading": "Articles to read", "items": [
       {"title": "What is a Product?", "url": "https://www.scrum.org/resources/blog/what-product-0", "note": "Scrum.org blog · Paul Grew"},
       {"title": "Product definition: What is a product?", "url": "https://www.aha.io/roadmapping/guide/product-management/what-is-a-product", "note": "Aha! product management guide"}
     ]}
   ]$aiwjson$::jsonb,
   'I have read both articles in this reading material.', null, null, null, null)
on conflict (id) do update
  set module_id = excluded.module_id, topic_number = excluded.topic_number, topic_title = excluded.topic_title,
      position = excluded.position, title = excluded.title, summary = excluded.summary,
      reading_minutes = excluded.reading_minutes, body = excluded.body,
      acknowledgment_text = excluded.acknowledgment_text, quiz_id = excluded.quiz_id,
      source_document_path = excluded.source_document_path, source_document_name = excluded.source_document_name,
      source_document_sha256 = excluded.source_document_sha256;

-- Self-check: the page is Topic 1's fifth lesson with exactly the two https links and no quiz.
do $$
begin
  if not exists (
    select 1 from public.course_subtopics s
     where s.id = 'm1-topic1-reading-material' and s.module_id = 2 and s.topic_number = 1 and s.position = 5
       and s.topic_title = (select t.topic_title from public.course_subtopics t where t.id = 'm1-mindset-of-a-pm')
       and s.quiz_id is null
       and (select array_agg(i ->> 'url' order by i ->> 'url')
              from jsonb_array_elements(s.body) b, jsonb_array_elements(b -> 'items') i
             where b ->> 'type' = 'links')
           = array['https://www.aha.io/roadmapping/guide/product-management/what-is-a-product',
                   'https://www.scrum.org/resources/blog/what-product-0']) then
    raise exception 'SELF-CHECK FAILED: reading material page not as expected';
  end if;
  if (select count(*) from public.course_subtopics where module_id = 2 and topic_number = 1) <> 5 then
    raise exception 'SELF-CHECK FAILED: Module 1 Topic 1 should have 5 lessons';
  end if;
end $$;

commit;
