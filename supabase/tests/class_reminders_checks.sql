-- =============================================================================
-- 20261201002600 verification — class reminders: who gets which reminder, when, and only once
-- =============================================================================
-- Throw-away users, registrations and a test class in 2096 inside a transaction, then ROLLBACK. Nothing is
-- persisted and nothing is emailed (the SQL functions only decide and record; the Edge Function sends).
-- Local / staging databases. Success: the last block raises the notice "ALL CLASS REMINDER CHECKS PASSED".
-- =============================================================================

begin;

-- Users: S1 regular student, S2 suspended, S3 email not confirmed, A admin (all registered, offline)
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8026-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cr-student@example.test',     now(), '{"full_name":"CR Student"}', now(), now()),
  ('00000000-0000-4000-8026-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cr-suspended@example.test',   now(), '{"full_name":"CR Suspended"}', now(), now()),
  ('00000000-0000-4000-8026-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cr-unconfirmed@example.test', null,  '{"full_name":"CR Unconfirmed"}', now(), now()),
  ('00000000-0000-4000-8026-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cr-admin@example.test',       now(), '{"full_name":"CR Admin"}', now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select u, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true, 'completion', 'offline',
       '90000026' || lpad(n::text, 2, '0'), 'CR-' || n, '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30'   -- test year IDs
  from (values ('00000000-0000-4000-8026-000000000001'::uuid, 1), ('00000000-0000-4000-8026-000000000002'::uuid, 2),
               ('00000000-0000-4000-8026-000000000003'::uuid, 3), ('00000000-0000-4000-8026-000000000004'::uuid, 4)) v (u, n);
insert into public.student_suspensions (user_id, reason) values ('00000000-0000-4000-8026-000000000002', 'class reminder test');
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8026-000000000004', 'class reminder test');

-- Classes on 10 Mar 2096: E1 class 4:40 PM, E2 guest lecture (no reminders), E3 all-day class, E4 unpublished class
do $$
declare e1 bigint; e2 bigint; e3 bigint; e4 bigint;
begin
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 90 · Module 1: Test A · Test B', 'live_session', '2096-03-10 16:40+05:30', '2096-03-10 18:00+05:30', false, 'offline', true, 'event', 1)
  returning id into e1;
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind)
  values ('Guest lecture test', 'guest_lecture', '2096-03-10 16:40+05:30', '2096-03-10 18:00+05:30', false, 'offline', true, 'event')
  returning id into e2;
  insert into public.cohort_events (title, category, start_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 91 · Module 1: all day', 'live_session', '2096-03-10 00:00+05:30', true, 'offline', true, 'event', 1)
  returning id into e3;
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 92 · Module 1: draft', 'live_session', '2096-03-10 16:40+05:30', '2096-03-10 18:00+05:30', false, 'offline', false, 'event', 1)
  returning id into e4;
  perform set_config('cr.e1', e1::text, true);
end $$;

-- Students only (the admin A is checked separately: since 20261204002900 admins get every reminder too)
create temporary table cr_users (user_id uuid primary key) on commit drop;
insert into cr_users values ('00000000-0000-4000-8026-000000000001'), ('00000000-0000-4000-8026-000000000002'),
                            ('00000000-0000-4000-8026-000000000003');

-- ===========================================================================
-- A. Programme classes have their time; other days are unchanged; the scheduler job exists
-- ===========================================================================
do $$
begin
  if (select count(*) from public.cohort_events
       where seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$' and not all_day
         and to_char(start_at at time zone 'Asia/Kolkata', 'HH24:MI') = '16:40'
         and to_char(end_at at time zone 'Asia/Kolkata', 'HH24:MI') = '18:00') <> 41 then
    raise exception 'FAIL A: the 41 classes must be 4:40 PM – 6:00 PM IST';
  end if;
  if (select to_char(start_at at time zone 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI') from public.cohort_events where seed_key = 'programme:class:02') <> '2026-12-04 16:40' then
    raise exception 'FAIL A: Class 2 must start Fri 4 Dec 2026, 4:40 PM IST';
  end if;
  if not (select all_day from public.cohort_events where seed_key = 'programme:holiday:2026-12-25')
     or not (select all_day from public.cohort_events where seed_key = 'programme:m1:due') then
    raise exception 'FAIL A: holidays and due dates stay all-day';
  end if;
  if not exists (select 1 from cron.job where jobname = 'class-reminders' and schedule = '*/5 * * * *' and active) then
    raise exception 'FAIL A: cron job';
  end if;
end $$;

-- ===========================================================================
-- B. Windows: 48h from 48 h to 24 h before, 24h until 2 h before, 2h until the start; only S1 qualifies
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; e1 bigint := current_setting('cr.e1')::bigint;
  n integer; k text;
begin
  select count(*) into n from private.class_reminders_due(t - interval '49 hours') d join cr_users c using (user_id);
  if n <> 0 then raise exception 'FAIL B: nothing is due 49 h before (got %)', n; end if;

  select count(*), min(d.kind) into n, k from private.class_reminders_due(t - interval '47 hours') d join cr_users c using (user_id);
  if n <> 1 or k <> '48h' then raise exception 'FAIL B: 47 h before: one 48h reminder for S1 only (got % %)', n, k; end if;
  if (select d.user_id from private.class_reminders_due(t - interval '47 hours') d join cr_users c using (user_id)) <> '00000000-0000-4000-8026-000000000001'
     or exists (select 1 from private.class_reminders_due(t - interval '47 hours') d join cr_users c using (user_id) where d.event_id <> e1) then
    raise exception 'FAIL B: suspended and unconfirmed users, guest lectures, all-day and unpublished classes get nothing';
  end if;
  -- 20261204002900: the admin gets the same reminder, once, as a user row
  if (select count(*) from private.class_reminders_due(t - interval '47 hours') d
       where d.user_id = '00000000-0000-4000-8026-000000000004' and d.event_id = e1 and d.kind = '48h') <> 1 then
    raise exception 'FAIL B: the admin gets the 48h reminder once';
  end if;
  if (select kind from private.class_reminders_due(t - interval '23 hours') d join cr_users c using (user_id)) <> '24h'
     or (select kind from private.class_reminders_due(t - interval '1 hour') d join cr_users c using (user_id)) <> '2h'
     or (select kind from private.class_reminders_due(t - interval '24 hours') d join cr_users c using (user_id)) <> '24h'
     or (select kind from private.class_reminders_due(t - interval '48 hours') d join cr_users c using (user_id)) <> '48h' then
    raise exception 'FAIL B: window boundaries';
  end if;
  -- 20261204003000: same-day reminder from 1 h 40 min before (3:00 PM for a 4:40 PM class); 1-day reminder until then
  if (select kind from private.class_reminders_due(t - interval '100 minutes') d join cr_users c using (user_id)) <> '2h'
     or (select kind from private.class_reminders_due(t - interval '101 minutes') d join cr_users c using (user_id)) <> '24h'
     or (select kind from private.class_reminders_due(t - interval '115 minutes') d join cr_users c using (user_id)) <> '24h'
     or (select kind from private.class_reminders_due(t - interval '2 hours') d join cr_users c using (user_id)) <> '24h' then
    raise exception 'FAIL B: same-day reminder starts at 3:00 PM (1 h 40 min before)';
  end if;
  select count(*) into n from private.class_reminders_due(t) d join cr_users c using (user_id);
  if n <> 0 then raise exception 'FAIL B: nothing once the class has started'; end if;
  if not exists (select 1 from public.class_reminders_preview(t - interval '47 hours') p where p.event_id = e1 and p.kind = '48h' and p.recipients >= 1) then
    raise exception 'FAIL B: preview lists the class with its recipient count';
  end if;
end $$;

-- ===========================================================================
-- C. Claim → finish: each reminder once; failures retried at most 3 times, only inside the window
-- ===========================================================================
do $$
declare t timestamptz := '2096-03-10 16:40+05:30'; r record; n integer; v_id bigint;
begin
  select * into r from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email = 'cr-student@example.test';
  if r.send_id is null or r.kind <> '48h' or r.full_name <> 'CR Student' or r.title not like 'Class 90%' then
    raise exception 'FAIL C: claim returns the 48h reminder with address, name and class';
  end if;
  if exists (select 1 from public.class_reminders_claim(t - interval '47 hours', 900) c where c.email like 'cr-%@example.test') then
    raise exception 'FAIL C: claimed twice';
  end if;
  n := public.class_reminders_finish(jsonb_build_array(jsonb_build_object('id', r.send_id, 'status', 'sent', 'message_id', '<test@brevo>')));
  if n <> 1 or (select status from private.class_reminder_sends where id = r.send_id) <> 'sent' then raise exception 'FAIL C: finish sent'; end if;
  if public.class_reminders_finish(jsonb_build_array(jsonb_build_object('id', r.send_id, 'status', 'failed'))) <> 0 then
    raise exception 'FAIL C: a sent reminder cannot be changed';
  end if;
  select count(*) into n from private.class_reminders_due(t - interval '30 hours') d join cr_users c using (user_id);
  if n <> 0 then raise exception 'FAIL C: 48h already sent, 24h not yet due'; end if;

  -- 24h reminder: fails 3 times, then it is not retried
  for i in 1..3 loop
    select c.send_id into v_id from public.class_reminders_claim(t - interval '23 hours', 900) c where c.email = 'cr-student@example.test';
    if v_id is null then raise exception 'FAIL C: attempt % of the 24h reminder not claimed', i; end if;
    perform public.class_reminders_finish(jsonb_build_array(jsonb_build_object('id', v_id, 'status', 'failed', 'error', 'test failure')));
  end loop;
  if (select attempts from private.class_reminder_sends where id = v_id) <> 3 then raise exception 'FAIL C: 3 attempts recorded'; end if;
  if exists (select 1 from public.class_reminders_claim(t - interval '23 hours', 900) c where c.email = 'cr-student@example.test') then
    raise exception 'FAIL C: retried more than 3 times';
  end if;
  -- the 2h reminder is independent
  if (select count(*) from public.class_reminders_claim(t - interval '1 hour', 900) c where c.email = 'cr-student@example.test' and c.kind = '2h') <> 1 then
    raise exception 'FAIL C: 2h reminder';
  end if;
  -- the same reminder cannot be recorded twice
  begin
    insert into private.class_reminder_sends (event_id, class_start_at, kind, user_id)
    select event_id, class_start_at, kind, user_id from private.class_reminder_sends where id = r.send_id;
    raise exception 'FAIL C: duplicate row accepted';
  exception when unique_violation then null; end;
end $$;

-- ===========================================================================
-- D. A class moved to a new time gets new reminders
-- ===========================================================================
do $$
declare e1 bigint := current_setting('cr.e1')::bigint; t2 timestamptz := '2096-03-17 16:40+05:30';
begin
  update public.cohort_events set start_at = t2, end_at = t2 + interval '80 minutes' where id = e1;
  if (select kind from private.class_reminders_due(t2 - interval '47 hours') d join cr_users c using (user_id)) <> '48h' then
    raise exception 'FAIL D: moved class gets a new 48h reminder';
  end if;
end $$;

-- ===========================================================================
-- E. Only the Edge Function (service_role) can use the reminder functions
-- ===========================================================================
set local role authenticated;
do $$
begin
  begin perform * from public.class_reminders_claim(now(), 1); raise exception 'FAIL E: a student claimed reminders';
  exception when insufficient_privilege then null; end;
  begin perform * from public.class_reminders_preview(now()); raise exception 'FAIL E: a student read the preview';
  exception when insufficient_privilege then null; end;
  begin perform * from private.class_reminder_sends; raise exception 'FAIL E: a student read the send log';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role anon;
do $$
begin
  begin perform public.class_reminders_finish('[]'::jsonb); raise exception 'FAIL E: anon finished reminders';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role service_role;
do $$
begin
  perform * from public.class_reminders_preview('2096-03-15 17:40+05:30');
  raise notice 'ALL CLASS REMINDER CHECKS PASSED';
end $$;
reset role;

rollback;
