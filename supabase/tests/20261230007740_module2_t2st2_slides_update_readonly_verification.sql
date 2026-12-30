-- READ-ONLY verification for supabase/migrations/20261230007740_module2_t2st2_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m2-segmentation-targeting', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m2-segmentation-targeting', 2, 'd9c11ecbd21091895a0dbcca90b519bda276eb2a01c44ffc104beb16ddbee083'),
  ('m2-segmentation-targeting', 3, '79e9cb986bb49901b0c1645caaf12b9a1fc7c044f57a5ed8944583c18cc07d18'),
  ('m2-segmentation-targeting', 4, 'e2f83576204c0237505132406ee0a394174960c24d773e1d0b51f9e49a20bfc0'),
  ('m2-segmentation-targeting', 5, '996ea7e773036935e0582976453f7fbbca0787c6b4cb2719f92c347d6809887a'),
  ('m2-segmentation-targeting', 6, '3cddc25f448c4c70e262ff19bf6f8ca8940e728e0c553a173c2b158def25cc3f'),
  ('m2-segmentation-targeting', 7, '20e7c77d23f6a258ac5db091a0af7028d09326f7a7a2e11b82f62c2f1679eeb0'),
  ('m2-segmentation-targeting', 8, 'e026f0be9c9ec154ca8f50970f331f95effdb414940b13bc01ca77e913d93234'),
  ('m2-segmentation-targeting', 9, '8ef9177dc52ec3094ba39890e6ac692424dcea1db5faede0c73b7dcacd7f3a39'),
  ('m2-segmentation-targeting', 10, '66db2671b6b55c06a855d3556cbda89424089ce76e776c94ecc0c9a459882f2c'),
  ('m2-segmentation-targeting', 11, '199966c9b35a51fe2c15632f7bb851d5eb666aaf1e586198ef8d69c3db2ff855'),
  ('m2-segmentation-targeting', 12, 'bc1e80c584645c955f6b39626989dd991bf38b7caeec5e889888c6f83b9dd7c8'),
  ('m2-segmentation-targeting', 13, '7e3212ebb29553aae2e4ffc64a433d7406ea5a566eab1846195474d41d472acf'),
  ('m2-segmentation-targeting', 14, '18962cc3c5ef43ebaad55afd9615c4d831c17c50a337853d68ad45b13b6eec68'),
  ('m2-segmentation-targeting', 15, '34fc9663f96b5a888f8a615375887dbfc9cb8073bf4123398cd36d1e00837e4c'),
  ('m2-segmentation-targeting', 16, 'fceda4fd0e07f2bae50ef30ce896fe519b1209414047016b9acfa347a980015c'),
  ('m2-segmentation-targeting', 17, '317ccf176ee0780b5831f446f9ee1ef62b568016a337667111dea072188cfe82'),
  ('m2-segmentation-targeting', 18, '026e02eccf7f70f89a7160a08ed70a30bae30f1352e58f1659f6348eda8319a6'),
  ('m2-segmentation-targeting', 19, 'fa7b922ab118d9f41cdf9873f29e933c8f04d3bf10673901500750f581f0dc8b'),
  ('m2-segmentation-targeting', 20, '7a47eca459a479f422b8c8a98bd89e16594750bcfbe7e2290df99e7f1b50be71'),
  ('m2-segmentation-targeting', 21, 'd384a31f9ae67c9730ab9981e63e082e7661275d6779dc64b795e04bd984aaa3'),
  ('m2-segmentation-targeting', 22, '2d4a3a8a879c331700c7cd1ceb371ebdd632a95a6fc49e9973b3a044cf56c312'),
  ('m2-segmentation-targeting', 23, '643168588bee6d997b47228c2dce8ff978a2cd0ae09a7053cd29c4e29b12beb3'),
  ('m2-segmentation-targeting', 24, '50183bc326c00b510275ce882f895ace442d372221f06a547cebd2e3ce993a83'),
  ('m2-segmentation-targeting', 25, '74c49b75a070abd65ff9d445d89e3a978af7691070e61261d06659761d4c7adc'),
  ('m2-segmentation-targeting', 26, 'f2bb34c61a9bd8eeb5385cdd9e05d7bff543fcac2f748db2b1691a4b996a0413'),
  ('m2-segmentation-targeting', 27, 'b714d1f5bd219e3985eae9bafdfdd2eaddf0b177e097858a82d289585e76eb22'),
  ('m2-segmentation-targeting', 28, 'b01045669b1b08615ecb0db504b3c68da436f2b34a1edb3c644f5808c4862715'),
  ('m2-segmentation-targeting', 29, 'a4afe55068b7f872b8ec554f9c7a9c3e6a5319419e6dcbf1bd1acbb2fafe1e73'),
  ('m2-segmentation-targeting', 30, '77060f40f18295fdb99e94faa968db650b7b32a7e7a9d93cc9d8a857ec170010'),
  ('m2-segmentation-targeting', 31, '28915737b9eecea14d8d1e80d0428a169686ac3e29f989124c10449e8fad2442'),
  ('m2-segmentation-targeting', 32, 'cc21849729a510b825070dc23542290c103ccb4984cde0aa006946070ae32d86'),
  ('m2-segmentation-targeting', 33, '6eb88f81c9822593cebbdc94c3b1cf73d7bbb0313a20b3c587081d0f44310b28'),
  ('m2-segmentation-targeting', 34, 'a87be013cf2fcd879e4df3cc301ef9106cf5f2abf6d9de73d333283b5e127aed'),
  ('m2-segmentation-targeting', 35, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m2-segmentation-targeting', 5, 'Segmentation and targeting', 35, '7bd602a6e190179426db40ff2932fddbadadc8811b828b813cc1f7c0f7a5c052')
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
