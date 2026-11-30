-- Test counter for year 2098 (committed so every parallel session draws from the same sequence), plus one
-- committed "anchor" test student (registered in 2097). Since 20261130002200 the first registration on a
-- database with NO students restarts numbering; the anchor keeps the parallel sessions on the normal path.
-- cleanup.sql removes both.
select private.student_id_sequence_v3('OF', 2098) as fixture;
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-4000-8098-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'conc-anchor@example.test', '{"full_name":"Conc anchor"}'::jsonb, now(), now())
on conflict (id) do nothing;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, created_at, updated_at)
values ('00000000-0000-4000-8098-000000000001', '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 2027, true, 'completion',
        'offline', '2097-01-10 10:00:00+05:30', '2097-01-10 10:00:00+05:30')
on conflict (user_id) do nothing;
