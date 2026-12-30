-- READ-ONLY verification for supabase/migrations/20261230007730_module2_t2st1_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m2-market-sizing', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m2-market-sizing', 2, '05721314204850a589cc3385f65b1d8c292e41caceb657ab0d8717c74067c673'),
  ('m2-market-sizing', 3, 'a4b1c6602c3f0a8fbf53fa58c6de2c0f10718692ce5011583ca34906c7f4d03e'),
  ('m2-market-sizing', 4, 'b5b73937de7808c9cdbb22424f55761b8010ea36a3912fe0f21db00b28c33c63'),
  ('m2-market-sizing', 5, 'bf5112450408aba175d9c987922b35498a31d2b992eec43ec55cd8fbb3149fb1'),
  ('m2-market-sizing', 6, '407d7f3a002cf2cf445040550bc4487806908caec2cf1c4d43afff39bfbd653e'),
  ('m2-market-sizing', 7, '6c9f1fca223f04ff7311ce6ac514624204661aa0fb6ab16ca1bd5144784582d6'),
  ('m2-market-sizing', 8, 'bf7c6d20e77087383c3d3272159f7452638b8fbc25e9ef5798fcefbf016b3fa9'),
  ('m2-market-sizing', 9, 'c1d7f24c1224920a6d2c3ab489c862add0305b28487e7407134a74ed7fc2d92d'),
  ('m2-market-sizing', 10, '10fc6dac6708b3e349723f020b3fac6b7047a522607efaa8c82a3a34d494318b'),
  ('m2-market-sizing', 11, '8edcd11459486667875e96303b72c525ac0c19117f4db4cfcc04b7050ef73a54'),
  ('m2-market-sizing', 12, 'c8a15723c8a5d8ef0a158fde902cd3dfb6fd59d751380464d3a9fb7f4fe74be0'),
  ('m2-market-sizing', 13, '8db100dbfab96a301140262233ac75fc1459818e42043c951e34d5ee1566e0a4'),
  ('m2-market-sizing', 14, 'f444b7fb02de1a8dc6d87543bee5d2b6fafa9dfc567dfb80d4e1c4a181950bf7'),
  ('m2-market-sizing', 15, 'a253bfe5fa6040c1db4467a2e13ba6c8604666054fb87e027c3b846156e48ba0'),
  ('m2-market-sizing', 16, 'fce85935d4252c605eada4c25439bcd9e277a601954060bde3295247681ed481'),
  ('m2-market-sizing', 17, 'd0c87cccf3371ffb5255287a23ac5e79c6c317b503dd365a82311764c269caa8'),
  ('m2-market-sizing', 18, 'e1f6ba71ff49d7193bdfe008bec690f632d3cca79710cbcecf2bb0a1b186b215'),
  ('m2-market-sizing', 19, '575edaa6c228ba8d697a832ba95b26dd5fd88d99048d5a6a46fad1c37db26bc8'),
  ('m2-market-sizing', 20, '6e08771138e408fbd4ec42159093d4b8877d1b560e3bee672035a3bda40b82f2'),
  ('m2-market-sizing', 21, '817c1d3dcb835c5767966f38528c05ad499b885f2fa0b2887ac634ffc997b048'),
  ('m2-market-sizing', 22, '6c7ee44f2f5f70a3a6b4ef846effa83157a81c812c5fe43f4f032103587cbcd7'),
  ('m2-market-sizing', 23, '94ccc6fe3cca2b2f2d3b1509ba66dfa48c2b79b765dbdd7679c413ea19f4a6d1'),
  ('m2-market-sizing', 24, '4e38dc174119b72d3745a394012c4c152bfdb7e9e35f24df7343239e1a0279c6'),
  ('m2-market-sizing', 25, 'cd0b28931bb05d01a023e6448aa47938e87d5b57f1de4aabc9928280cdceb28a'),
  ('m2-market-sizing', 26, '6a10e41ed75bec064d42aca02fc7b33affd987ebf2b8ae270bb2dbbf3db445da'),
  ('m2-market-sizing', 27, '1583cf90523b734fcc33c68f848e905ecbfdfa53c2b67e786f964ba193765a57'),
  ('m2-market-sizing', 28, '0306071ed9d60078bb7965ef23d562385e56a83c3c62db72c5a1016a2c377dd9'),
  ('m2-market-sizing', 29, 'b049e88287da044012cb1c7abae5ce96088082048768705c091e1029aefbd501'),
  ('m2-market-sizing', 30, 'be319549b48104b34ec525c891fec6414c073c0d19c3b721f3477ccf49ba60e7'),
  ('m2-market-sizing', 31, 'eccd3c46f725e917b59e459f6d446402955b35fc9a87c485b77d98d51180844f'),
  ('m2-market-sizing', 32, 'e2ba264e42f9f682294a35db341ffcedba99c1e2e74bd391c3113c275223c313'),
  ('m2-market-sizing', 33, '01b5cf28776bd5829013798ebfe1e367c2670366310afd8341dd5e0220987aca'),
  ('m2-market-sizing', 34, '90ee9cdcedc163ce38fe9b934261de65a4c58e4b09879c19f30813d4996d0a00'),
  ('m2-market-sizing', 35, 'b5b0efbc801eb74327cb2130ba97afc7f085f49f98aecb323eef4870a0e4a7f7'),
  ('m2-market-sizing', 36, '7720bf990d9a246f377979d23bc807fcb50875a4f91e5871dfcc0c3233d8e5d4'),
  ('m2-market-sizing', 37, '61a86f27690295306cd6f8501349277224e7729a1b79252e793297bf81cb58a2')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m2-market-sizing', 4, 'Market sizing', 37, '11783fb3eb4f53cd4bd9ece856596a351c96a2ffe57b35993c93bb3ab2cd28e5')
)
select e.id,
       s.position = e.pos and s.title = e.title and s.module_id = 3 and s.topic_number = 2 as same_place_and_title,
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
