-- READ-ONLY verification for supabase/migrations/20261230007400_module1_topic3_slides_update.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m1-ai-in-pm-workflow', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m1-ai-in-pm-workflow', 2, '3cc12b92a21c87b985b938258d4b5658f9848e4008a64c85080e54a1c8bde017'),
  ('m1-ai-in-pm-workflow', 3, 'cb5b3496e184294cd56c2c610aea975653126ddd6aab1f810f85f9a216a83631'),
  ('m1-ai-in-pm-workflow', 4, '75ee459cfc99f7b360f596cff0a46db267b37b98a0e29ef12405520d533fd431'),
  ('m1-ai-in-pm-workflow', 5, '6c627808d4f7513410f0811e85abe2c0aaa6b28aa584fa1adbd19616d1fea148'),
  ('m1-ai-in-pm-workflow', 6, 'da18b978c267986c88a4e1f9ed51ec133286c302167753de69356435bba58bb8'),
  ('m1-ai-in-pm-workflow', 7, '32d329f35ed225854eebf52262e00dc2185b242779c8e9ab225dc2c0b205a081'),
  ('m1-ai-in-pm-workflow', 8, 'efbdf62bf2a6920485444545db29126e16eedf03ef18c7ec4ff82050e7dfe200'),
  ('m1-ai-in-pm-workflow', 9, 'c103e37692c5f59e4a8e5db1f50f6b0c7ae3cbda808e82a48a4f6f395acf236a'),
  ('m1-ai-in-pm-workflow', 10, '13c0260e3c9131d9712e03b16c77190b5961ec4a1b663610de8643e7840b0c99'),
  ('m1-ai-in-pm-workflow', 11, '2f4a6f098231a60163b60319fa2643f1b516a6a0a9f3c5e01f9a9f512a2925a6'),
  ('m1-ai-in-pm-workflow', 12, '582bda33000652d535529686618a4ae4740581aad5840db43b05059ba69b4e32'),
  ('m1-ai-in-pm-workflow', 13, '3fb3870bfac294c09b32584b305d8fb8a3a31bbf114d9ceb10b196f405bc86a3'),
  ('m1-ai-in-pm-workflow', 14, 'a75b49dbb642a8ef03cff3cbe43f7d180240599ca6d8d3fd388d9800aa37dd3c'),
  ('m1-ai-in-pm-workflow', 15, '10898d9fcb301a92e5e42dcda902cc880fe85f7e4d84789a205decacaa28a990'),
  ('m1-ai-in-pm-workflow', 16, '0f91b28dd461b1aaf35581b10ac69ba585acc4aae1a69bf91e1c6a951345e418'),
  ('m1-ai-in-pm-workflow', 17, 'b95e411f22f06f03b05a16f6e55b620cdb432bcb808a103205ed5e946d703687'),
  ('m1-ai-in-pm-workflow', 18, '0949faf055a92f89256e8904617e0cc3f69735c920b4d70b178d5f3e6c7faa96'),
  ('m1-ai-in-pm-workflow', 19, '934f77d005003271b860989236a4f2d905554704b34316d124ab397648afb3a7'),
  ('m1-ai-in-pm-workflow', 20, '8ec66f856ab130d4e19fa14501b3eb5f104a80652d1ea575c604d20e392c8b64'),
  ('m1-ai-in-pm-workflow', 21, '6a89cf86481510bebf7b365a31693da021faed252689a7ea9ef2b993b19caddd'),
  ('m1-ai-in-pm-workflow', 22, '3f78737b1f7edd95e6d02ec4dc1bea4ef805f509515a9922c586463215107fa5'),
  ('m1-ai-in-pm-workflow', 23, '900d54f12c5335fd0fa5816db88c1e628bc78bba7ec41d14677540118c9b37de'),
  ('m1-ai-in-pm-workflow', 24, 'ba782c28509c81b6acdcf6e050f924a4e1d9bf0d8b6d1453255592d1c93f89a0'),
  ('m1-ai-in-pm-workflow', 25, 'd7b7b0298dcf14949720e8e19f8ba55ce2443af046f2290f610171b204d7422b'),
  ('m1-ai-in-pm-workflow', 26, '5427e1b4265c73f971c89d50209c73911923e3004b338b63a061c411eee74887'),
  ('m1-ai-in-pm-workflow', 27, '52c54ef4e6807708d72aed3769b44daba9fae73a21a83aff93e7fd987986acdd'),
  ('m1-ai-in-pm-workflow', 28, 'b88a21f9a8c7388372b30ef91656a4e72fd3ccd018851ff38094f9e98af94a57'),
  ('m1-ai-in-pm-workflow', 29, '9bb0d405786bfbd42a28a7aa2d7c0438c77f0d899989b0734862b1a8751c230b'),
  ('m1-ai-in-pm-workflow', 30, '7e4300d97724aea2caf9abc22a2b6b83d596c4f19be2769d1a06380ee549bb8a'),
  ('m1-ai-in-pm-workflow', 31, '64fcbaf28eaf23c4365a1984a869e7159cde8c54bde5119c5ad5eed11bc2f740'),
  ('m1-ai-in-pm-workflow', 32, '4442e5d1ebb8bcbc7f73a2a12bc572744933c64b054b854f2b1b79c52c20964a'),
  ('m1-ai-in-pm-workflow', 33, '4267791780ca86a975ddc2cdec809e51771d865b42c1d1d54e038f2f39dc0485'),
  ('m1-ai-in-pm-workflow', 34, 'a9843c554d301659ae62808eb153a5280519d418a64d6ab79c0c64ed5bd4536c'),
  ('m1-ai-in-pm-workflow', 35, '14e942cc51e3c7b4ee314d4371c3d0f3c4a78f982f5a624f7b513fea2021798d'),
  ('m1-ai-in-pm-workflow', 36, '0be373ad5fdfe2e4a6c87ca3df14df265c1ff8aec1f29c7f4c7ea66b33f9899c'),
  ('m1-ai-in-pm-workflow', 37, '0e30bfaf4848ad35dab70668b2bf563c20fed8e7986e08191cc1e44c4d83b55c')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m1-ai-in-pm-workflow', 12, 'AI in the PM workflow', 37, '37aa45be8814b8f1996871f6b1474a575f9a9b6ddc8d1ef15bd9b4a68863aea8')
)
select e.id,
       s.position = e.pos and s.title = e.title and s.module_id = 2 and s.topic_number = 3 as same_place_and_title,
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
