begin;
create temp table me on commit drop as select gen_random_uuid() as id;
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  select id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'conc-' || id || '@example.test', '{"full_name":"Conc"}'::jsonb, now(), now() from me;
select pg_sleep_until('__BARRIER__'::timestamptz);
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year, agreed_to_code_of_conduct, registration_source, learning_mode, created_at, updated_at)
  select id, '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 2027, true, 'completion', 'offline', '2098-01-10 10:00:00+05:30', '2098-01-10 10:00:00+05:30' from me;
select pg_sleep(3);
select s.student_code, to_char(clock_timestamp(), 'HH24:MI:SS.MS') as done_at from public.student_registrations s join me on me.id = s.user_id;
