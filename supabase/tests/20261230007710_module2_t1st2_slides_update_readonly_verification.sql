-- READ-ONLY verification for supabase/migrations/20261230007710_module2_t1st2_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m2-market-research-process', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m2-market-research-process', 2, 'd0a39ab0d7e9418d597f8d847183b328433ed58ca2704fa97a14689b2222bc29'),
  ('m2-market-research-process', 3, '82e067c75f039a18501fe2c78dd2bed19122d47a8aabf833a23ff6f9df2da9cb'),
  ('m2-market-research-process', 4, 'cdb23c03b933e9edc7ba7c85e054d84eece9eabc17c238f15d731a3bcc66a636'),
  ('m2-market-research-process', 5, '285e7803a5661f99fcf8dbf8d39c042389c8df2174d512f9121ee6132af86a1f'),
  ('m2-market-research-process', 6, '318adb66170b42b58bfaae65f5ed69e3ec2125618ed49e787ea02469c45e44d4'),
  ('m2-market-research-process', 7, '0d8c0836c101714e65d1cbc32a1947e2fe4d12fd1e193d27fd23014b8edfe124'),
  ('m2-market-research-process', 8, 'd63c16d05d8ba14988cd553c4efcc7e93f62c6ef4c293be3f2445778f0d45fd6'),
  ('m2-market-research-process', 9, 'afd4918fc5a8ee75d819bc1dc558fc85075e3f5cb8009baa08a877ec076e39ff'),
  ('m2-market-research-process', 10, '04ea70675ac1b376bb9f23c9e75f0d64b18260aee8869a1a61cc673e0f94133a'),
  ('m2-market-research-process', 11, '55da8e7f49411e9f807af26b0d63e8bf6385ab0c94af2e60cbc7d6803579447c'),
  ('m2-market-research-process', 12, '8ed4e7a8961cf6da6b26ee626736dbba6ebe224505f575f63bc56fb167e15204'),
  ('m2-market-research-process', 13, '172560b5ae6ccb4e652941afb8ee5c53fd7564f0948706adb2dc48fab683753a'),
  ('m2-market-research-process', 14, 'c069385e02827fd7686887a0e4b7703adba848f1491cda30422a59269863625a'),
  ('m2-market-research-process', 15, '987154ae427ffd4c0d5234b591ba69a94585aed5ebe59bbb4f1751b9fc168035'),
  ('m2-market-research-process', 16, 'd61f33cae9416a656c13deb0aa5ea971305eb0436a7c339c7721a8dc46f6bf27'),
  ('m2-market-research-process', 17, 'ed43ae779c7a79486532c22b3d13ff44554577b9dced5e78d45f0154457fd3a3'),
  ('m2-market-research-process', 18, 'dde0f3666b94fe818d8f3247b6bcfa3603abc9df002b10d545b4513df58e98ef'),
  ('m2-market-research-process', 19, '00f74fbc40330e158ab3e05061dda5abb463d9d9614e4544d3affe43ecbefc07'),
  ('m2-market-research-process', 20, 'b6930ae95fbacb47a4bc5646ddf20c3f14802c0a82c252bb3234a9aa45ddfc77'),
  ('m2-market-research-process', 21, '0998212a79737a309383b1ba72d9188ddb18ca973990bdebfaf9be4e79c759c4'),
  ('m2-market-research-process', 22, '2d32711e9cb21b990f69ad341eca3b2070ce9909d84125784c92a05b4d2400b4'),
  ('m2-market-research-process', 23, '815aaa12ae8f84bcbbef2260b281093345fbda73b2b2a7364b8868910f45d4fe'),
  ('m2-market-research-process', 24, '7b59f30c015025a027cd084f450f021c98b208e938a5dda5566c573eac84a2c0'),
  ('m2-market-research-process', 25, '9874430da00a7c8c73a51dabc3aa6c174ee8e512fb5e16d907e350291be41579')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m2-market-research-process', 2, 'The market research process', 25, 'f00b0addc91117d30877fc94ca08657d52533d0ce61b5877a8a3ae4b1bed5f7e')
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
