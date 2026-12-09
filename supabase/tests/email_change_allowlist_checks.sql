-- =============================================================================
-- 20261209004000 checks — a student's confirmed email change carries over to the invite list
-- Local / staging databases only.
-- =============================================================================
-- Changes auth.users.email directly (what Supabase Auth does once the new address is confirmed) inside a
-- transaction that is ROLLED BACK. Nothing is persisted and no email is sent.
-- Finishing with the notice "ALL EMAIL CHANGE CHECKS PASSED" means every check passed.
--
-- Users: e1 registered + invited (renamed), e2 invited but not registered (untouched),
--        e3 registered + invited, new email already on the list (untouched).
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000040' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'email-change-' || n || '@example.test', jsonb_build_object('full_name', 'Email ' || n), now(), now()
  from unnest(array['e1', 'e2', 'e3']) n;

insert into private.registration_allowlist (email, source, note)
values ('email-change-e1@example.test', 'initial', 'batch list'),
       ('email-change-e2@example.test', 'initial', null),
       ('email-change-e3@example.test', 'initial', null),
       ('taken-e3@example.test', 'admin', null);

do $$
declare base jsonb := jsonb_build_object('full_name', 'Email Student', 'mobile', '9000004001', 'date_of_birth', '2003-03-03',
  'city', 'Kochi', 'college', 'CUSAT', 'college_id_number', 'E1', 'degree', 'BCA', 'branch', 'Apps', 'year_of_study', '2nd year',
  'graduation_year', 2028, 'learning_mode', 'offline', 'preferred_slot', 'Weekday evenings', 'main_device', 'Laptop',
  'agreed_to_code_of_conduct', true);
  ev bigint;
begin
  perform private.apply_registration('00000000-0000-4000-8000-0000000040e1', base, 'email_signup');
  perform private.apply_registration('00000000-0000-4000-8000-0000000040e3', base || '{"mobile":"9000004003"}', 'email_signup');
  -- a reminder that went to e1's invited address before they registered
  insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind, module_number)
  values ('Class 97 · Module 1: Email test', 'live_session', '2097-03-10 16:40+05:30', '2097-03-10 18:00+05:30', false, 'offline', true, 'event', 1)
  returning id into ev;
  insert into private.class_reminder_sends (event_id, class_start_at, kind, invited_email, status)
  values (ev, '2097-03-10 16:40+05:30', '24h', 'email-change-e1@example.test', 'sent');
end $$;

-- ===========================================================================
-- A. Registered + invited: the entry follows the new email (send log too)
-- ===========================================================================
update auth.users set email = 'New-E1@Example.test' where id = '00000000-0000-4000-8000-0000000040e1';
do $$
begin
  if exists (select 1 from private.registration_allowlist where email = 'email-change-e1@example.test')
     or not exists (select 1 from private.registration_allowlist where email = 'new-e1@example.test' and source = 'initial'
                     and note like 'batch list · email changed by the student on %') then
    raise exception 'FAIL: invite-list entry did not follow the email change';
  end if;
  if (select invited_email from private.class_reminder_sends where invited_email like '%e1@example.test') <> 'new-e1@example.test' then
    raise exception 'FAIL: reminder send log not updated with the renamed entry';
  end if;
  if (select email from public.profiles where id = '00000000-0000-4000-8000-0000000040e1') <> 'New-E1@Example.test' then
    raise exception 'FAIL: profiles.email no longer follows auth.users';
  end if;
end $$;

-- ===========================================================================
-- B. Not registered: untouched.  C. New email already on the list: untouched (and the change still happens).
-- ===========================================================================
update auth.users set email = 'other-e2@example.test' where id = '00000000-0000-4000-8000-0000000040e2';
update auth.users set email = 'taken-e3@example.test' where id = '00000000-0000-4000-8000-0000000040e3';
do $$
begin
  if not exists (select 1 from private.registration_allowlist where email = 'email-change-e2@example.test')
     or exists (select 1 from private.registration_allowlist where email = 'other-e2@example.test') then
    raise exception 'FAIL: an unregistered person''s invite-list entry changed';
  end if;
  if not exists (select 1 from private.registration_allowlist where email = 'email-change-e3@example.test')
     or (select email from auth.users where id = '00000000-0000-4000-8000-0000000040e3') <> 'taken-e3@example.test' then
    raise exception 'FAIL: clash with an existing entry not handled';
  end if;
  raise notice 'ALL EMAIL CHANGE CHECKS PASSED';
end $$;

rollback;
