-- READ-ONLY verification for supabase/migrations/20261230007700_module2_t1st1_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m2-ansoff-matrix', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m2-ansoff-matrix', 2, '7b495e831017c58117156085085f48e2915eb96ee0db6411529649067b320180'),
  ('m2-ansoff-matrix', 3, '8a7a0d374c20d88bfe75369c88beefa0c2e246c17be211848612412ce919c21b'),
  ('m2-ansoff-matrix', 4, '9e8ec373ec1f111cae803ea365bbe0469bd92b0894132d966612f5075fb4c841'),
  ('m2-ansoff-matrix', 5, '2afd876694cc8922b3f532e0cef4571d7ec96dcf8dd0b8875a1de45cf0885749'),
  ('m2-ansoff-matrix', 6, '3112e8e51ff980f9640f08fffe868bc6d2959e927ae0650831e6ff432830d2d4'),
  ('m2-ansoff-matrix', 7, 'bcec9c1ff0f67d8a383cb0fa4aeb5d12f7371f4ed1acef335bfa22e1cd415ae4'),
  ('m2-ansoff-matrix', 8, '8251c8bbb68307a37b39e43ae439361f7d1fa01283842f7077714cf62b5e5058'),
  ('m2-ansoff-matrix', 9, 'd7705e822c63a7580871bc1864b5747d1ebbef1bb6a00449006d2493420a1aae'),
  ('m2-ansoff-matrix', 10, '786871c39f63d57149b3a7e45db7e592baac90a2261b2b558eea0a7ea4f1732f'),
  ('m2-ansoff-matrix', 11, '41e5db59591d06980dc195c8af36aae1d6db05d9aa432219ad00ef1e7b0ac7b4'),
  ('m2-ansoff-matrix', 12, '5698804876e3cf3edc01087744efd6fca6aa685402d9d8443eb422bba00fc56c'),
  ('m2-ansoff-matrix', 13, '99ce9e392defbd7f78e488cb83faecc7098406a5ec6ba3d7f7766af694583bd6'),
  ('m2-ansoff-matrix', 14, 'a643c1e7c44ff92a4904a7a88677dfbb5cdcfeb55e29aa4abdd75d05ac2cf950'),
  ('m2-ansoff-matrix', 15, '9f80e368f143d501a86efecf80d0f9cbe8f8a99f2e0e432d6c31bd02bd93b16b'),
  ('m2-ansoff-matrix', 16, '0007a39d09818724697356313dac39bfc8a3e74b3c9efc87f1b9c48230c27cc4'),
  ('m2-ansoff-matrix', 17, '40ae8fa2083e2605f94e01c3ab45224e51b479176178200a485971f95438784d'),
  ('m2-ansoff-matrix', 18, '6b16e7f001424f1045fd1c3d3987260df6ecdd334b321c963c5e04c629b2520a'),
  ('m2-ansoff-matrix', 19, '38a18a7c534efdd501117100ef754970f3451a199d2bafc8fbd7d1ad54d3202f'),
  ('m2-ansoff-matrix', 20, '01a87a3ff49ac1b85a37d8acbeda207f1471c5519129ec603e28d0cc60f30e13'),
  ('m2-ansoff-matrix', 21, '32d175b16bf2518329cc317d9aabb1574a7553cc8761fad12ef4cbcac0f40cb3'),
  ('m2-ansoff-matrix', 22, 'c5e97e04c5ea837888c925e75005a520ab9d32637ec5d53c6d674d10155d1333'),
  ('m2-ansoff-matrix', 23, '79bf05895c844790dd07cb8f32060d0d2c3b565f810b053c4add877d1c31a1f6'),
  ('m2-ansoff-matrix', 24, 'ae8268d635f00cd2a40bfb0e63ce49f976b0a44893e28370fb901aacbe334112'),
  ('m2-ansoff-matrix', 25, '58d73239023d1b056aff1d7337505775c1f1a7cdc6959b858cc7ac1be3bb071c'),
  ('m2-ansoff-matrix', 26, 'c6ad9d200a8ba6fb7ebbd7ce424f2aecade41602cf2b0262978ac965d4351539'),
  ('m2-ansoff-matrix', 27, '6827415a64070350407986f482642c17340366d2b461222f0e2957d61a5cba99'),
  ('m2-ansoff-matrix', 28, '7917f1c37217370105b850bbd67b15b015ed31a607952eb16ec29376e776ebfa'),
  ('m2-ansoff-matrix', 29, 'a924b65802784baf04e0aa0c6f92e4b62da4ac05d829cf14509819c7ced053de'),
  ('m2-ansoff-matrix', 30, '57f38024e18f2bad5f18638996e9ccb34d0e5cf359cdcdacfb5d33142838e751'),
  ('m2-ansoff-matrix', 31, 'e816825ee81cfd57e70a07ae412650bcf8969d940f95a2e333c2157ff9519244'),
  ('m2-ansoff-matrix', 32, 'ca243101b0d294130c7d07586d2338030d3af7035753b874f1fb3ff05422c6e1'),
  ('m2-ansoff-matrix', 33, '39a4d717907313372cbf1570b28823b4de6aaad3d10054383530ade0b250a742'),
  ('m2-ansoff-matrix', 34, '3f249e6c2452e84b7111596454090283df11d4d5a075493ca16b9cc5fdee5688'),
  ('m2-ansoff-matrix', 35, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m2-ansoff-matrix', 1, 'Introduction to Ansoff''s Matrix', 35, '2f33784feaf5570693415c61de77eaeb1b4181600ea6e6f58cd3c141fd1495f2')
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
