-- =============================================================================
-- 20270102007900 — remove the QR-code ("scanner") slides at the end of the slide decks
-- =============================================================================
-- Run AFTER 20261231007800. Single transaction; re-runnable (a deck already trimmed is left as it is).
--
-- The user asked (2 Jan 2027) to remove the slide with a QR code at the end of every module deck. A QR scan of all
-- 439 stored slide images found 9, each the last slide(s) of its deck:
--   - the feedback-form QR ("A product succeeds only when it works for its users, so your perspective matters.")
--     at the end of 7 Module 1 and Module 2 decks;
--   - "Please give feedback" and "Scan for the brochure" (slides 23 and 24) at the end of the Module 0 orientation deck.
-- (Slide 2 of "What is a product", the website's QR, is not an end slide and stays.)
--
-- Each removed slide is matched by lesson, slide number AND the sha256 of its image, and must be the deck's last
-- slide(s), so no other slide is renumbered. Removed: the image row (public.course_slide_images) and the slide's
-- entry in the lesson's slides block (number, size and text). Everything else is unchanged: lesson ids, titles,
-- positions, summaries, reading minutes, quizzes, links, and every student's progress.
--
-- ROLLBACK: supabase/rollback/20270102007900_remove_qr_slides.down.sql (puts the 9 images and entries back)
-- =============================================================================

begin;

create temp table qr_slide on commit drop as
select * from (values
  ('l0-program-introduction', 23, '412f418085030dc4f624a50d712b3ae952bce48c04eca52be6594aa26beeea59'),
  ('l0-program-introduction', 24, '837d714e0be7046da6c722d2354da2a5a74ff7eaf835e098aa8bc6c425db9e46'),
  ('m1-mindset-of-a-pm', 14, 'b88da2853dabecb0152924d794b15570931d5fb568404cc4316928e61c101de1'),
  ('m1-product-lifecycle-stages', 25, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b'),
  ('m1-product-vs-engineering', 24, '948c48c8d4f41e2aa4d32fd25380adf1530b9a41732958ca914fcd0a06aede41'),
  ('m1-value-vs-price', 27, '1a938e502fa03ee7b93f0a5a99f0f24a1b7b8cbc5b6b9725344a7c32b09e9220'),
  ('m2-ansoff-matrix', 35, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b'),
  ('m2-primary-secondary-research', 18, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b'),
  ('m2-segmentation-targeting', 35, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b')
) as t(subtopic_id, slide_no, sha256);

create temp table qr_deck on commit drop as
select * from (values
  ('l0-program-introduction', 24, 22),
  ('m1-mindset-of-a-pm', 14, 13),
  ('m1-product-lifecycle-stages', 25, 24),
  ('m1-product-vs-engineering', 24, 23),
  ('m1-value-vs-price', 27, 26),
  ('m2-ansoff-matrix', 35, 34),
  ('m2-primary-secondary-research', 18, 17),
  ('m2-segmentation-targeting', 35, 34)
) as t(subtopic_id, slides_before, slides_after);

-- PRE-CHECK: every deck has exactly one slides block, its images match its entries, and it is either untouched
-- (slides_before, with the QR slides at the end) or already trimmed (slides_after).
do $$
declare r record; v_imgs int; v_entries int; v_blocks int;
begin
  for r in select * from qr_deck loop
    select count(*) into v_imgs from public.course_slide_images i where i.subtopic_id = r.subtopic_id;
    select count(*), max(jsonb_array_length(b -> 'slides')) into v_blocks, v_entries
      from public.course_subtopics s, jsonb_array_elements(s.body) b where s.id = r.subtopic_id and b ->> 'type' = 'slides';
    if v_blocks <> 1 then raise exception 'PRE-CHECK FAILED: % has % slides blocks', r.subtopic_id, v_blocks; end if;
    if v_imgs <> v_entries then raise exception 'PRE-CHECK FAILED: % has % images but % entries', r.subtopic_id, v_imgs, v_entries; end if;
    if v_imgs = r.slides_before then
      if (select max(slide_no) from public.course_slide_images where subtopic_id = r.subtopic_id) <> r.slides_before
         or exists (select 1 from qr_slide q where q.subtopic_id = r.subtopic_id
                     and not exists (select 1 from public.course_slide_images i
                                      where i.subtopic_id = q.subtopic_id and i.slide_no = q.slide_no and i.sha256 = q.sha256
                                        and encode(sha256(decode(i.data, 'base64')), 'hex') = q.sha256)) then
        raise exception 'PRE-CHECK FAILED: % does not end with the expected QR slide image(s)', r.subtopic_id;
      end if;
    elsif v_imgs <> r.slides_after then
      raise exception 'PRE-CHECK FAILED: % has % slides (expected % or %)', r.subtopic_id, v_imgs, r.slides_before, r.slides_after;
    end if;
  end loop;
end $$;

delete from public.course_slide_images i
 using qr_slide q
 where i.subtopic_id = q.subtopic_id and i.slide_no = q.slide_no and i.sha256 = q.sha256;

update public.course_subtopics s
   set body = (select jsonb_agg(case when b ->> 'type' = 'slides'
                                     then jsonb_set(b, '{slides}', (select jsonb_agg(e order by (e ->> 'n')::int)
                                                                      from jsonb_array_elements(b -> 'slides') e
                                                                     where (e ->> 'n')::int <= d.slides_after))
                                     else b end order by o)
                 from jsonb_array_elements(s.body) with ordinality x(b, o))
  from qr_deck d
 where s.id = d.subtopic_id
   and exists (select 1 from jsonb_array_elements(s.body) b where b ->> 'type' = 'slides' and jsonb_array_length(b -> 'slides') > d.slides_after);

-- SELF-CHECK: each deck now has slides_after images and entries, numbered 1..N, and no QR image is left.
do $$
declare r record;
begin
  for r in select * from qr_deck loop
    if (select count(*) from public.course_slide_images where subtopic_id = r.subtopic_id) <> r.slides_after
       or (select max(slide_no) from public.course_slide_images where subtopic_id = r.subtopic_id) <> r.slides_after
       or (select jsonb_array_length(b -> 'slides') from public.course_subtopics s, jsonb_array_elements(s.body) b
            where s.id = r.subtopic_id and b ->> 'type' = 'slides') <> r.slides_after
       or (select max((e ->> 'n')::int) from public.course_subtopics s, jsonb_array_elements(s.body) b, jsonb_array_elements(b -> 'slides') e
            where s.id = r.subtopic_id and b ->> 'type' = 'slides') <> r.slides_after then
      raise exception 'SELF-CHECK FAILED: %', r.subtopic_id;
    end if;
  end loop;
  if exists (select 1 from public.course_slide_images i join qr_slide q on q.subtopic_id = i.subtopic_id and q.sha256 = i.sha256) then
    raise exception 'SELF-CHECK FAILED: a QR slide image is still there';
  end if;
end $$;

commit;
