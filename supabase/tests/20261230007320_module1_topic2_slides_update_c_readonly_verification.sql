-- READ-ONLY verification for supabase/migrations/20261230007320_module1_topic2_slides_update_c.sql (run with --read-only).
-- One row per lesson. After the migration every boolean column is true, matching_slides = expected_slides
-- and unexpected_slides = 0. progress_rows (all students, these lessons, count only) must equal the count
-- taken before the migration: the migration does not touch student progress.
with img(subtopic_id, slide_no, sha256) as (values
  ('m1-value-migration', 1, '2bdd642d7e9ade9dc23a46fc34bb17c7b014ad74177648c0320b74b2309dbcc0'),
  ('m1-value-migration', 2, '9b92d0ee8563077eb4ebdec9bfe527c1f313e633132b495d134740aa6da04f14'),
  ('m1-value-migration', 3, 'd26ce67e5dcd79c3ed6aaffed03c1d7a2e378a1e298b661431a6bbd3604061b7'),
  ('m1-value-migration', 4, '8a1606c7f20892bd2f99660902790df48cc0ec39e5bad7e9ae78724d9bd6933e'),
  ('m1-value-migration', 5, '06de02d5a58ef48e83bf63f509f3b8c1467aa74f27f5f1bb08e25e040b52a305'),
  ('m1-value-migration', 6, 'f32588ee3a311e66b6707ef6dbf16e554a6fa4c58deac8d3de86e9c8110747be'),
  ('m1-value-migration', 7, '7f5097b18b4500632586a6e5f52b984f9f618fd3543013f2dc9f9d7447196d81'),
  ('m1-value-migration', 8, '71e2f6b7f50636050513ac203290046b119afe41cf1482f251cad2b1ca9b8af7'),
  ('m1-value-migration', 9, '96848ab858366c8435c3c9dfd146e454a590ad806b693e590001a0c7581c5704'),
  ('m1-value-migration', 10, 'c32ec69eba242b14bdf176b69e1fd092dc4c34f691e6c359342404d06bf3eba7'),
  ('m1-value-migration', 11, '7fc9730c09d66451a1133457235c0b17c6f8092daf65297142754948364c9d30'),
  ('m1-value-migration', 12, '7f8f79e813bbd59edba3f01d617f46c412b401a7024bf13d556a57686b8db078'),
  ('m1-value-migration', 13, 'de6f73c25d75d293e075487932e7f2146b423bdc4bff6cc206bddccc15250153'),
  ('m1-value-migration', 14, '3316b40cf76e927abb4b9691d6ddbd3f1774d425790bf7cd42be4c4c895bc82f'),
  ('m1-value-migration', 15, '1d9ff7a0acf8ab94e3f7c216b5e07bc8386a036ad530a99a998d0f120de75762'),
  ('m1-value-migration', 16, 'df11529ef08393d1f78ff140560279a116f0bfb1d5dfd043eb5795070f0dfb80'),
  ('m1-value-migration', 17, 'ca1b73c708d009bad80d8eac04c8e3a20beeffdec3b05c089338a60a14c03119'),
  ('m1-value-migration', 18, '6c4c06342647902858f8409ee947e3da8757e71a97280e3954d81306515274c3'),
  ('m1-value-migration', 19, '0b1b9a052bdc0f4c817ff1e3217aad464d5a85b55714fbd45ab996713a9e0d8c'),
  ('m1-value-migration', 20, 'ef0524a64633869db3bb96aa6b1ea29c7644c5757bd22b306a4932b7e579a1af'),
  ('m1-value-migration', 21, '5c5394802b392dd74a6da1aef631bd01156e06bd20da9a2b0b4482e715ede4ae'),
  ('m1-value-migration', 22, 'fafaa53ec5567e54cda90f5ce74d2f0ca602726748fad4705a042d1d40f12d30'),
  ('m1-value-migration', 23, 'fcf1c5c0e8f9f1c227b89a73423f7ab177d946c460c42517d1087e1328bcbad0'),
  ('m1-value-migration', 24, '4cf577a7743a7e7aa163fab27645ba995f56ba69a8f98cb971e5f2381798ecb2'),
  ('m1-value-migration', 25, '28db732e2bb1ef27ba9830b27540373ec583a1cfca116b632c1d52227819d4e7'),
  ('m1-value-migration', 26, 'e0c813dd372b49808894f2011b3aae59ad1b97d5b990d103fee65e283cf70be8'),
  ('m1-value-migration', 27, 'fa42135b56eeda6c72149e0c1c706e81270405dd63f1e00a8eea6866be3a67f9'),
  ('m1-value-migration', 28, '480d25f8b619b544e75258d28c086146c8707ccbfc5c75c68626b462269d469f'),
  ('m1-value-migration', 29, 'e249bef1fd17553095b644382468dc0c4209283d8f8f7f1fd5a095e194cd5547'),
  ('m1-value-migration', 30, '921a3977a84482559d70638b42b56e7d27d40425a9b02fb51fb3943819f7d48c'),
  ('m1-value-migration', 31, 'a260f1295d2d06c87612614d12974f64d8da472771069b6c4012e29f6a773d73'),
  ('m1-value-migration', 32, '2a01361accce023ba61f2a519f2764402f6541a4ff30c662fa7c8bef84d970e8'),
  ('m1-value-migration', 33, 'cc4ac5791a3139fd77841410f8276fccb83d579ffad86511079f9a83cba3339b'),
  ('m1-value-migration', 34, '550741c7f183ad18411e1409d4385b0eaecd594471dfba1bed4c89899aff3a85'),
  ('m1-value-migration', 35, '2785a4893ae46348cd867c4bbf7a55ca11916e426d85978a8ed7af2d42c2eabf'),
  ('m1-value-migration', 36, '74e61cf591dd002436cdaf23a734b5f9299ec5f1633ce21a64d8893ddc46fd4e'),
  ('m1-value-migration', 37, '4efaf2a972840a6bdf48ed8a7f1d6496ea700f930a768257ac87a71821f7b7ed'),
  ('m1-value-migration', 38, 'f3bfab612cb7e0e91a5af3e7c58b3ca1fb861a99bf9b98045278d35be73c98f5'),
  ('m1-value-migration', 39, '857e4e40f6fef8280dfdaafa1f7ffc42dcbdf85c0632eba35949d1961f4a0b21'),
  ('m1-value-migration', 40, '857e4e40f6fef8280dfdaafa1f7ffc42dcbdf85c0632eba35949d1961f4a0b21'),
  ('m1-value-migration', 41, 'a7d0fb3c537802b7a5409357627a5adfe4f380b2179f9a844e9517977d4ade5b'),
  ('m1-value-migration', 42, 'b53206bb951e15ff930a76efd82c18d5509878f71d2e1fdae1f1d46948838496'),
  ('m1-value-migration', 43, '35f44c103cbebc730ee75ad2c4b890a5f532063db936e41869aa50d35c8befb9')
), expected(id, pos, title, slides, pdf_sha256) as (values
  ('m1-value-migration', 10, 'Value migration', 43, '635f0302dd6cf99f013407886c26cfa949d9a62fa32e0b17ec2bd3b6141402cd')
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
