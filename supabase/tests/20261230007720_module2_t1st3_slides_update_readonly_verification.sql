-- READ-ONLY verification for supabase/migrations/20261230007720_module2_t1st3_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m2-primary-secondary-research', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m2-primary-secondary-research', 2, '91d06816e75bfacf863aeac6f3a0589e752126cd18fa74df8e898192d73664cf'),
  ('m2-primary-secondary-research', 3, 'ab81ccbf5a17ed9acf255a61420e6c263771db8e74b760623c967fd706735321'),
  ('m2-primary-secondary-research', 4, 'e4e6a60ff4051a39365fd678cb15ee8099b755737e2edcec36d872fdcc99c531'),
  ('m2-primary-secondary-research', 5, '66c245f414fe9bc1e55ad93bdcf327682965d3694915337b468a0b3fe572ebb8'),
  ('m2-primary-secondary-research', 6, '08ecc2813f35006f7c1995d8f00b65d90004440df636af5138110de03f0d6bdd'),
  ('m2-primary-secondary-research', 7, '645e5dd39a0bb78ed3966ddbe964326266650704cb4fce1561f4aaef9f935eb4'),
  ('m2-primary-secondary-research', 8, '93742b1a0da9496f54978f1a5a14936282ff8c8995897759a7912c628740af5f'),
  ('m2-primary-secondary-research', 9, '3a8ef69dd6a7da0a7428cfac80bbd3d520004eb56f35978fea7a86eae87465b5'),
  ('m2-primary-secondary-research', 10, '73352e51ff4adad78bf47630c7768c42f48b6f4d3393b425ce7a396a4337550a'),
  ('m2-primary-secondary-research', 11, '1a50acf6b6d49fc8c75b7a37ff0d3ca74fa7b29fd16f990703b0d715fb1e3b94'),
  ('m2-primary-secondary-research', 12, '96c1ecdbea8b6a56fb9ee482e305246b01ac20afa168a8169b34bc26630c38bb'),
  ('m2-primary-secondary-research', 13, 'f4ddaaa8cf2135c9255cbe3abba376c61481d7e2ce00696bd060fa5659f25402'),
  ('m2-primary-secondary-research', 14, 'dc1049dd2f7e6dce5444434fa083f0fa2a986a2b5ade5b4a40d323bc7c5b41ec'),
  ('m2-primary-secondary-research', 15, '3db03f5e02bfa33aa472ddab8008928d862fcbc5b8435d1d380edf89dee9621b'),
  ('m2-primary-secondary-research', 16, '3f70322d5ca9ea798b1658b62ed12fa828e6c3c273b40658e10168bc384f91a9'),
  ('m2-primary-secondary-research', 17, '2f8a4301490b8df0e2b05eaec19beaefceddd301895f2156777d57bd695b370c'),
  ('m2-primary-secondary-research', 18, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m2-primary-secondary-research', 3, 'Primary vs. secondary research', 18, 'a0b75174a95295a128f25a2538a1a9b7dc34162163e456d12a8da4f04aa79f19')
)
select e.id,
       s.position = e.pos and s.title = e.title and s.module_id = 3 and s.topic_number = 1 as same_place_and_title,
       coalesce(s.body -> 0 ->> 'type' = 'slides' and jsonb_array_length(s.body -> 0 -> 'slides') = e.slides, false) as new_slides_block,
       s.source_document_sha256 = e.pdf_sha256 as new_pdf,
       s.quiz_id,
       (s.quiz_id is null and not exists (select 1 from jsonb_array_elements(s.body) b where b ->> 'type' = 'quiz'))
         or (s.body -> -1 ->> 'type' = 'quiz' and s.body -> -1 ->> 'quiz_id' = s.quiz_id
             and (select count(*) from public.quiz_questions qq where qq.quiz_id = s.quiz_id) > 0) as quiz_intact,
       e.slides as expected_slides,
       (select count(*) from public.course_slide_images i join img m using (subtopic_id, slide_no)
         where i.subtopic_id = e.id and i.sha256 = m.sha256 and encode(sha256(decode(i.data, 'base64')), 'hex') = m.sha256) as matching_slides,
       (select count(*) from public.course_slide_images i where i.subtopic_id = e.id
           and (i.subtopic_id, i.slide_no) not in (select subtopic_id, slide_no from img)) as unexpected_slides,
       (select count(*) from public.lesson_progress p where p.lesson_id in (e.id, e.id || '-reading')) as progress_rows
  from expected e left join public.course_subtopics s on s.id = e.id
 order by e.pos;
