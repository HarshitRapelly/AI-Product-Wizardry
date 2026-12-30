-- READ-ONLY verification for supabase/migrations/20261230007310_module1_topic2_slides_update_b.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m1-marketing-and-product-strategy', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m1-marketing-and-product-strategy', 2, 'fb56a9b5a189e833d4101ed8f213cfbafb1ee19c1e15cc0ab3dd9309f4431440'),
  ('m1-marketing-and-product-strategy', 3, '0987177a7884b5d659909a1cb78c3ac1ae863f71c9dd47289d299fbca8803877'),
  ('m1-marketing-and-product-strategy', 4, '06be1f61fad82f826138c07b7262dd75c5ed90b91787c11dfc0589ad49201223'),
  ('m1-marketing-and-product-strategy', 5, '537d0e3a97ba5b89eeb6e682452d1319defef0b4c25e9bee6a41a7ed4ea2915a'),
  ('m1-marketing-and-product-strategy', 6, '6a0e8ef071ed47e4ad84c03955dcb422ed117b9d59ddedd87268ea7117d56f9a'),
  ('m1-marketing-and-product-strategy', 7, '69fef9a925cf0727120efe74ca4c15055cd2dddc7b8b4339a152e53297d3ef13'),
  ('m1-marketing-and-product-strategy', 8, 'd6fa3a6e1f9312480b8b0c8ba91fbb585432bffaa2e7a7b2bd51bc86cc7cccdc'),
  ('m1-marketing-and-product-strategy', 9, '7c22a1aa0f600bcbc66f00caf7551f637541337c50bd59576c31392ac7e44eca'),
  ('m1-marketing-and-product-strategy', 10, '7b4203204fe6a0a436e0dda50099d34af17e971d95fa9ef1f9d917694c06ee26'),
  ('m1-marketing-and-product-strategy', 11, '3c20f5482efb2dbffc60f5ab2abb18650609fea5097c9500ccbf4e9a43b22f97'),
  ('m1-marketing-and-product-strategy', 12, '28c49fff80ff0bc31b7b5a7507a52b2fcc80ff8c4117b3b74048f055421e45bd'),
  ('m1-marketing-and-product-strategy', 13, '1245da4281af2c0c84c629350a1e563f3660f39e5050dafd1b2965495e23822c'),
  ('m1-marketing-and-product-strategy', 14, '7f2580a69d0765ad252e9eaa0bd4f8fff4cc8b98826c6fdf1f6b1e5e564c571a'),
  ('m1-marketing-and-product-strategy', 15, '1027a69ccd638ec76d393853c98a24ed3276204de4af8daeb703a85ecb73bc06'),
  ('m1-marketing-and-product-strategy', 16, '341551d7c0f7cce29bee2e7539916bf5dfa0aa85e6b1b55726b78815356f7242'),
  ('m1-marketing-and-product-strategy', 17, '1fd9597323f24afd153a71f9a4ee10392b9daee4f7c716756247884ef8d1c7e7'),
  ('m1-marketing-and-product-strategy', 18, '25acc51bda5138a362136a8ff07ee976bef9131afc9c1652976b4d4112e46df4'),
  ('m1-marketing-and-product-strategy', 19, '50c642d6fd6e0f73ca27705a4cc147f68ebb746ce83aa7a8f92abd864607b78c'),
  ('m1-marketing-and-product-strategy', 20, '464704521656abfd8db8a70f486a150cc99c330d1ecbb0a1023c22fdf2b1b307'),
  ('m1-marketing-and-product-strategy', 21, '5660cb5047042e8eae25ef89575644501a032c5bce8de2aeb47511cd5ae01c75'),
  ('m1-marketing-and-product-strategy', 22, '95a2b129b217d59763a5e639861ec011c45b80d629b7c4e12b0b95e3d5a929c5'),
  ('m1-marketing-and-product-strategy', 23, '815eadcf41219a00f86cc5cc68e262cf33a985f8f90214b422c860317eeaf228'),
  ('m1-marketing-and-product-strategy', 24, '400ae09cf2c1ac1dcad90971e31912363945f596a2ed4a31aa89fd49909319a9'),
  ('m1-marketing-and-product-strategy', 25, '77edf97c4624765420cbd5b134ca9a6773a8b01eed265f9e585e99807ea61531'),
  ('m1-product-lifecycle-stages', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m1-product-lifecycle-stages', 2, 'd06f465c6853b89530350603a7d0f3e2548b657826eb15e4ca4184879c8eef3a'),
  ('m1-product-lifecycle-stages', 3, '16393d611e19ca566a823b8e6b81cdf2d40ab253e14037e210dd89d181a88082'),
  ('m1-product-lifecycle-stages', 4, 'f166f9a5deb817723f7d179fcec6ad9a4a7d4674185647f41e1f06ec62c23384'),
  ('m1-product-lifecycle-stages', 5, '2c80016ad43b1ff4600b6f839dbdf9b628c3bcdf708b0bb51f2d44973659a451'),
  ('m1-product-lifecycle-stages', 6, '07ce0235261ba32b69c7473a2286180ee55fc3d90bd4059b9cfc0cadb511e10f'),
  ('m1-product-lifecycle-stages', 7, '073e8fee5604bbc96c4c7770a7e57e5c0e6d62d0b39bf31564a6ce7c42688076'),
  ('m1-product-lifecycle-stages', 8, '432d706544761a23ee7f64abba8956572a72eb52baeec0c39ba0af7bae749e06'),
  ('m1-product-lifecycle-stages', 9, '96e4d1570d0bb8b2298e4e7b2c8ef354cd0199548e3e439f9d7b512e7eb7b372'),
  ('m1-product-lifecycle-stages', 10, 'b2ddb618bb1e11d27f8ad6e6b832d3e593e1e48ed864be5be7dd280e1eeaa2c5'),
  ('m1-product-lifecycle-stages', 11, '193f40cfc98986863835963e901b1335d59b2a497d06fe86d556407bb933faa4'),
  ('m1-product-lifecycle-stages', 12, '014c43e176ff464e65a2e8288ca9adf22ddcbe6b2de75dcdff8a9b3ef328d1c2'),
  ('m1-product-lifecycle-stages', 13, '2505fc0cd996e3e529c0e6aa5529d380e2a1000f725cc682a9ea4ae9668c93d9'),
  ('m1-product-lifecycle-stages', 14, '889b4c2b0ae6368b2c6f9b2ffa2d3712ba59bd228a634ab3c6810c8a9d881c8e'),
  ('m1-product-lifecycle-stages', 15, '0e5351a2a019cecf68616b56ee896e8ade37ee7bd6608f0fecac2de787541123'),
  ('m1-product-lifecycle-stages', 16, '89029a7ddf540f06b3d1df17f31f6299ee3b36e438b558fce890aebd424e2b40'),
  ('m1-product-lifecycle-stages', 17, 'f7734f95a9dbf17cf675124b095b3df003ce23438106527ff137813c845b6128'),
  ('m1-product-lifecycle-stages', 18, '49bae0bd01cba121f813ac290487728b2d13c678cedc3e96978ed2cd34c16dcc'),
  ('m1-product-lifecycle-stages', 19, '85b8a1ff361c5dfc55c871ab8963cdbc017ea9d58f3e73058a717d9ffc4209cf'),
  ('m1-product-lifecycle-stages', 20, '3a0986955493d2801a3e869f9101ef1b0744c790a06f9224a45e4f923a408e0f'),
  ('m1-product-lifecycle-stages', 21, '25acf78cf27c495c1e8ed67f22f2d3c0b3e5b139532b76d5f61d46f318c3989f'),
  ('m1-product-lifecycle-stages', 22, '56a9abd9b1bd3e0c40000a60ad6e9fce71df59c2011896a060cb527d98523362'),
  ('m1-product-lifecycle-stages', 23, '20ec962c388060cda7f1a72f73c9a8aefb4a17c89a6deaf9c124931fe3616607'),
  ('m1-product-lifecycle-stages', 24, '05e08689a955b9a7281d76c1757512ca2996501c6494aab8812a9b54cbd2d3f8'),
  ('m1-product-lifecycle-stages', 25, '53d3de82c4a8b7ee7eb5e4d7aa31b9eab4fbf9a9691a38831dbfc11bb05cf36b')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m1-marketing-and-product-strategy', 8, 'Marketing strategy and product strategy', 25, 'd9206a41063f888118530af4d00b98dbdd0bb87ed8db3ab689939d1b140c89ef'),
  ('m1-product-lifecycle-stages', 9, 'Stages of product Lifecycle', 25, '6c68669b43a55be96ce44051f17a3fdd4ea386322656d2d2f5b649dfdcb273a5')
)
select e.id,
       s.position = e.pos and s.title = e.title and s.module_id = 2 and s.topic_number = 2 as same_place_and_title,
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
