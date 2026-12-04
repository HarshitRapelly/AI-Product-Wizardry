-- =============================================================================
-- 20261204003000 verification — class reminders for allowed emails that have not registered or applied yet
-- =============================================================================
-- Throw-away users, allowed emails, an application and a test class in 2096 inside a transaction, then ROLLBACK.
-- Nothing is persisted or emailed. Local / staging databases (afterwards on staging run
-- student_id_counter_restore_staging_only.sql). Success: the notice "ALL INVITED REMINDER CHECKS PASSED".
-- =============================================================================

begin;

-- Allowed emails: invited (no account), student (registered), applied (pending application), admin (admin
-- account), later (registers between the 48h and the 24h reminder)
insert into private.registration_allowlist (email, source, note) values
  ('cri-invited@example.test', 'initial', 'invited reminder test'),
  ('cri-student@example.test', 'initial', 'invited reminder test'),
  ('cri-applied@example.test', 'initial', 'invited reminder test'),
  ('cri-admin@example.test',   'initial', 'invited reminder test'),
  ('cri-later@example.test',   'initial', 'invited reminder test');
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8030-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cri-student@example.test', now(), '{"full_name":"CRI Student"}', now(), now()),
  ('00000000-0000-4000-8030-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cri-admin@example.test',   now(), '{"full_name":"CRI Admin"}', now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8030-000000000001', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003001', 'CRI-1', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');   -- test year IDs
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8030-000000000003', 'invited reminder test');
insert into private.registration_applications (email, full_name, mobile, details, status)
values ('cri-applied@example.test', 'CRI Applied', '9000003011', '{"learning_mode":"offline"}', 'pending');

do $$
declare e1 bigint;
begin
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 94 · Module 1: Test A · Test B', 'live_session', '2096-03-10 16:40+05:30', '2096-03-10 18:00+05:30', false, 'offline', true, 'event', 1)
  returning id into e1;
  perform set_config('cri.e1', e1::text, true);
end $$;

-- ===========================================================================
-- A. Who is due: invited and later as allowed emails; student, admin and applicant once each in their own way
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; e1 bigint := current_setting('cri.e1')::bigint; got text;
begin
  select string_agg(d.invited_email, ',' order by d.invited_email) into got
    from private.class_reminders_due(t - interval '47 hours') d
   where d.event_id = e1 and d.invited_email like 'cri-%';
  if got is distinct from 'cri-invited@example.test,cri-later@example.test' then
    raise exception 'FAIL A: allowed emails due = cri-invited, cri-later only (got %)', got;
  end if;
  if (select count(*) from private.class_reminders_due(t - interval '47 hours') d
       where d.event_id = e1 and d.user_id in ('00000000-0000-4000-8030-000000000001', '00000000-0000-4000-8030-000000000003')) <> 2
     or (select count(*) from private.class_reminders_due(t - interval '47 hours') d
          join private.registration_applications a on a.id = d.application_id
         where d.event_id = e1 and a.email = 'cri-applied@example.test') <> 1 then
    raise exception 'FAIL A: student and admin once as users, the applicant once as an application';
  end if;
  if exists (select 1 from private.class_reminders_due(t - interval '47 hours') d
              where num_nonnulls(d.user_id, d.application_id, d.invited_email) <> 1) then
    raise exception 'FAIL A: each due row has exactly one recipient';
  end if;
end $$;

-- ===========================================================================
-- B. Claim: allowed emails come back with invited = true, no name; each only once
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; r record;
begin
  create temporary table cri_claimed on commit drop as
    select * from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email like 'cri-%@example.test';
  select * into r from cri_claimed where email = 'cri-invited@example.test';
  if r.send_id is null or not r.invited or r.applicant or r.full_name is not null or r.kind <> '48h' then
    raise exception 'FAIL B: the allowed email is claimed with invited = true and no name';
  end if;
  if (select count(*) from cri_claimed) <> 5
     or (select count(*) from cri_claimed where invited) <> 2
     or (select count(*) from cri_claimed where applicant) <> 1 then
    raise exception 'FAIL B: 5 reminders (2 invited, 1 applicant, student, admin), got %', (select count(*) from cri_claimed);
  end if;
  if exists (select 1 from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email like 'cri-%@example.test') then
    raise exception 'FAIL B: claimed twice';
  end if;
  perform public.class_reminders_finish((select jsonb_agg(jsonb_build_object('id', send_id, 'status', 'sent')) from cri_claimed));
end $$;

-- ===========================================================================
-- C. Registering in between: no second 48h reminder; the 24h reminder goes to the new student account
-- ===========================================================================
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8030-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cri-later@example.test', now(), '{"full_name":"CRI Later"}', now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8030-000000000002', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003002', 'CRI-2', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; e1 bigint := current_setting('cri.e1')::bigint;
begin
  if exists (select 1 from private.class_reminders_due(t - interval '30 hours') d
              where d.event_id = e1 and (d.user_id = '00000000-0000-4000-8030-000000000002' or d.invited_email = 'cri-later@example.test')) then
    raise exception 'FAIL C: no second 48h reminder after registering';
  end if;
  if (select count(*) from private.class_reminders_due(t - interval '23 hours') d
       where d.event_id = e1 and d.user_id = '00000000-0000-4000-8030-000000000002') <> 1
     or exists (select 1 from private.class_reminders_due(t - interval '23 hours') d where d.invited_email = 'cri-later@example.test') then
    raise exception 'FAIL C: the 24h reminder goes to the student account, not the allowed email';
  end if;
  -- same-day reminder at 3:00 PM for the allowed email that has still not registered
  if (select kind from private.class_reminders_due(t - interval '100 minutes') d where d.invited_email = 'cri-invited@example.test') <> '2h' then
    raise exception 'FAIL C: same-day reminder for the allowed email at 3:00 PM';
  end if;
end $$;

-- ===========================================================================
-- D. Send log rules: an allowed email once per reminder; exactly one recipient per row
-- ===========================================================================
do $$
declare e1 bigint := current_setting('cri.e1')::bigint;
begin
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind, invited_email)
    values (e1, '2096-03-10 16:40+05:30', '48h', 'cri-invited@example.test');
    raise exception 'FAIL D: duplicate allowed-email reminder accepted';
  exception when unique_violation then null; end;
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id, invited_email)
    values (e1, '2096-03-10 16:40+05:30', '2h', '00000000-0000-4000-8030-000000000001', 'cri-invited@example.test');
    raise exception 'FAIL D: reminder with two recipients accepted';
  exception when check_violation then null; end;
end $$;

-- ===========================================================================
-- E. Students cannot use the reminder functions
-- ===========================================================================
set local role authenticated;
do $$
begin
  begin perform * from public.class_reminders_claim(now(), 1); raise exception 'FAIL E: a student claimed reminders';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role service_role;
do $$
begin
  perform * from public.class_reminders_preview('2096-03-08 17:40+05:30');
  raise notice 'ALL INVITED REMINDER CHECKS PASSED';
end $$;
reset role;

rollback;
