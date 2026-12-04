-- =============================================================================
-- 20261204002700 verification — class reminders for people with a pending / approved application
-- =============================================================================
-- Throw-away users, applications and a test class in 2096 inside a transaction, then ROLLBACK. Nothing is
-- persisted and nothing is emailed. Local / staging databases (afterwards on staging run
-- student_id_counter_restore_staging_only.sql, as for every suite that registers test students).
-- Success: the last block raises the notice "ALL APPLICANT REMINDER CHECKS PASSED".
-- =============================================================================

begin;

-- Accounts: S registered student, L registers later, A admin (not registered), X suspended (not registered)
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8027-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cra-student@example.test',   now(), '{"full_name":"CRA Student"}', now(), now()),
  ('00000000-0000-4000-8027-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cra-admin@example.test',     now(), '{"full_name":"CRA Admin"}', now(), now()),
  ('00000000-0000-4000-8027-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cra-suspended@example.test', now(), '{"full_name":"CRA Suspended"}', now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8027-000000000001', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000002701', 'CRA-1', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');   -- test year IDs
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8027-000000000003', 'applicant reminder test');
insert into public.student_suspensions (user_id, reason) values ('00000000-0000-4000-8027-000000000004', 'applicant reminder test');

-- Applications: pending, approved (not registered), rejected, the registered student's email, an admin's email,
-- a suspended account's email, and one who registers between the 48h and the 24h reminder
create temporary table cra_apps (tag text primary key, id bigint) on commit drop;
with ins as (
  insert into private.registration_applications (email, full_name, mobile, details, status)
  values ('cra-pending@example.test',   'CRA Pending',   '9000002711', '{"learning_mode":"offline"}', 'pending'),
         ('cra-approved@example.test',  'CRA Approved',  '9000002712', '{"learning_mode":"offline"}', 'approved'),
         ('cra-rejected@example.test',  'CRA Rejected',  '9000002713', '{"learning_mode":"offline"}', 'rejected'),
         ('cra-student@example.test',   'CRA Student',   '9000002714', '{"learning_mode":"offline"}', 'pending'),
         ('cra-admin@example.test',     'CRA Admin',     '9000002715', '{"learning_mode":"offline"}', 'pending'),
         ('cra-suspended@example.test', 'CRA Suspended', '9000002716', '{"learning_mode":"offline"}', 'pending'),
         ('cra-later@example.test',     'CRA Later',     '9000002717', '{"learning_mode":"offline"}', 'pending')
  returning id, email)
insert into cra_apps select split_part(split_part(email, '@', 1), '-', 2), id from ins;

-- Class on 10 Mar 2096, 4:40 PM
do $$
declare e1 bigint;
begin
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 93 · Module 1: Test A · Test B', 'live_session', '2096-03-10 16:40+05:30', '2096-03-10 18:00+05:30', false, 'offline', true, 'event', 1)
  returning id into e1;
  perform set_config('cra.e1', e1::text, true);
end $$;

-- ===========================================================================
-- A. Who is due: the student, pending and approved applications; not rejected, registered, admin, suspended
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; e1 bigint := current_setting('cra.e1')::bigint; got text;
begin
  select string_agg(who, ',' order by who) into got
    from (select coalesce(a.tag, case d.user_id when '00000000-0000-4000-8027-000000000001' then 'student' end) as who
            from private.class_reminders_due(t - interval '47 hours') d
            left join cra_apps a on a.id = d.application_id
           where d.event_id = e1
             and (a.id is not null or d.user_id = '00000000-0000-4000-8027-000000000001')) z;
  if got is distinct from 'approved,later,pending,student' then
    raise exception 'FAIL A: due at 47 h should be approved,later,pending,student — got %', got;
  end if;
  if exists (select 1 from private.class_reminders_due(t - interval '47 hours') d
              where num_nonnulls(d.user_id, d.application_id, d.invited_email) <> 1) then   -- invited_email: 20261204003000
    raise exception 'FAIL A: each due row is for exactly one student, application or allowed email';
  end if;
  if not exists (select 1 from public.class_reminders_preview(t - interval '47 hours') p where p.event_id = e1 and p.recipients >= 4) then
    raise exception 'FAIL A: preview counts applicants';
  end if;
end $$;

-- ===========================================================================
-- B. Claim returns applicants with their application name and the applicant flag; each only once
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; r record; s record;
begin
  create temporary table cra_claimed on commit drop as
    select * from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email like 'cra-%@example.test';
  select * into r from cra_claimed where email = 'cra-pending@example.test';
  if r.send_id is null or not r.applicant or r.full_name <> 'CRA Pending' or r.kind <> '48h' or r.title not like 'Class 93%' then
    raise exception 'FAIL B: claim returns the pending applicant (name from the application, applicant = true)';
  end if;
  select * into s from cra_claimed where email = 'cra-student@example.test';
  if s.send_id is null or s.applicant then
    raise exception 'FAIL B: the registered student is claimed once, as a student (applicant = false)';
  end if;
  -- 4 = student + pending + approved + later; 5th = the admin account (20261204002900: admins get every reminder)
  if (select count(*) from cra_claimed) <> 5
     or (select count(*) from cra_claimed where email = 'cra-admin@example.test' and not applicant) <> 1 then
    raise exception 'FAIL B: 5 test reminders claimed, the admin once as a normal recipient (got %)', (select count(*) from cra_claimed);
  end if;
  if exists (select 1 from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email like 'cra-%@example.test') then
    raise exception 'FAIL B: claimed twice';
  end if;
  perform public.class_reminders_finish((select jsonb_agg(jsonb_build_object('id', send_id, 'status', 'sent')) from cra_claimed));
  if exists (select 1 from private.class_reminder_sends x join cra_claimed c on c.send_id = x.id where x.status <> 'sent') then
    raise exception 'FAIL B: finish marks applicant reminders sent';
  end if;
end $$;

-- ===========================================================================
-- C. Registering in between: no second 48h reminder; the 24h reminder goes to the new student account
-- ===========================================================================
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8027-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cra-later@example.test', now(), '{"full_name":"CRA Later"}', now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8027-000000000002', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000002702', 'CRA-2', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; e1 bigint := current_setting('cra.e1')::bigint; later bigint;
begin
  select id into later from cra_apps where tag = 'later';
  if exists (select 1 from private.class_reminders_due(t - interval '30 hours') d
              where d.event_id = e1 and (d.user_id = '00000000-0000-4000-8027-000000000002' or d.application_id = later)) then
    raise exception 'FAIL C: no second 48h reminder after registering';
  end if;
  if (select count(*) from private.class_reminders_due(t - interval '23 hours') d
       where d.event_id = e1 and d.user_id = '00000000-0000-4000-8027-000000000002') <> 1
     or exists (select 1 from private.class_reminders_due(t - interval '23 hours') d where d.application_id = later) then
    raise exception 'FAIL C: the 24h reminder goes to the student account, not the application';
  end if;
end $$;

-- ===========================================================================
-- D. Send log rules: exactly one recipient; an application reminder only once
-- ===========================================================================
do $$
declare e1 bigint := current_setting('cra.e1')::bigint; p bigint;
begin
  select id into p from cra_apps where tag = 'pending';
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind, application_id)
    values (e1, '2096-03-10 16:40+05:30', '48h', p);
    raise exception 'FAIL D: duplicate application reminder accepted';
  exception when unique_violation then null; end;
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind) values (e1, '2096-03-10 16:40+05:30', '2h');
    raise exception 'FAIL D: reminder without a recipient accepted';
  exception when check_violation then null; end;
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id, application_id)
    values (e1, '2096-03-10 16:40+05:30', '2h', '00000000-0000-4000-8027-000000000001', p);
    raise exception 'FAIL D: reminder with two recipients accepted';
  exception when check_violation then null; end;
end $$;

-- ===========================================================================
-- E. Students and anon still cannot use the reminder functions
-- ===========================================================================
set local role authenticated;
do $$
begin
  begin perform * from public.class_reminders_claim(now(), 1); raise exception 'FAIL E: a student claimed reminders';
  exception when insufficient_privilege then null; end;
  begin perform * from private.class_reminders_due(now()); raise exception 'FAIL E: a student read the due list';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role service_role;
do $$
begin
  perform * from public.class_reminders_preview('2096-03-08 17:40+05:30');
  raise notice 'ALL APPLICANT REMINDER CHECKS PASSED';
end $$;
reset role;

rollback;
