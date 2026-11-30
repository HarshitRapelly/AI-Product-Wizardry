-- =============================================================================
-- 20261130002300 behaviour test — registration only for listed emails; applications from everyone else
-- Run AFTER 20261130002300. Local / staging only. One transaction, ROLLED BACK at the end.
-- Ends with the notice "ALL REGISTRATION ALLOWLIST CHECKS PASSED". The test switch
-- aiw.registration_allowlist_bypass is NOT used here (the real rule is tested).
--
--   1  email sign-up: a listed email registers; an unlisted one gets an account but NO registration
--   2  completion (after Google sign-in): refused for an unlisted email, saved for a listed one
--   3  register-page check: true for listed (any case / spaces), false otherwise; anonymous visitors may ask
--   4  application: unlisted → 'pending' (details saved, never a password); listed → 'allowed' (nothing saved);
--      a repeat within seconds is not a second row; invalid details are refused
--   5  nobody but admins can read the list or the applications
--   6  admin: list + detail; approve → email added to the list (audit entry) → that person can now register;
--      reject → not allowed; rejecting an earlier approval takes it back (unless already registered)
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8023-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'al-admin@example.test', '{"full_name":"AL Admin"}', now(), now()),
  ('00000000-0000-4000-8023-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'al-google-out@example.test', '{"full_name":"Google Outsider"}', now(), now()),
  ('00000000-0000-4000-8023-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'al-google-in@example.test', '{"full_name":"Google Listed"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8023-000000000001', 'allowlist test');
-- The listed emails of this test (the real list is left as it is)
insert into private.registration_allowlist (email, source, note) values
  ('al-listed@example.test', 'initial', 'test'), ('al-google-in@example.test', 'initial', 'test');

-- 1. email sign-up (registration details sent with the new account)
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8023-000000000011', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'AL-Listed@Example.test',
   '{"full_name":"Listed L","aiw_registration":{"full_name":"Listed L","mobile":"9000002311","date_of_birth":"2004-05-10","city":"Hyderabad","college":"JNTU","degree":"B.Tech","branch":"CSE","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-11"}}', now(), now()),
  ('00000000-0000-4000-8023-000000000012', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'al-outsider@example.test',
   '{"full_name":"Outsider O","aiw_registration":{"full_name":"Outsider O","mobile":"9000002312","date_of_birth":"2004-05-10","city":"Hyderabad","college":"JNTU","degree":"B.Tech","branch":"CSE","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-12"}}', now(), now());
do $$
begin
  if not exists (select 1 from public.student_registrations where user_id = '00000000-0000-4000-8023-000000000011') then
    raise exception 'FAIL 1: a listed email (other letter case) was not registered';
  end if;
  if not exists (select 1 from public.profiles where id = '00000000-0000-4000-8023-000000000012') then
    raise exception 'FAIL 1: the outsider''s sign-up itself must not fail';
  end if;
  if exists (select 1 from public.student_registrations where user_id = '00000000-0000-4000-8023-000000000012') then
    raise exception 'FAIL 1: an unlisted email was registered';
  end if;
  begin
    perform private.apply_registration('00000000-0000-4000-8023-000000000012',
      '{"full_name":"Outsider O","mobile":"9000002312","date_of_birth":"2004-05-10","city":"Hyderabad","college":"JNTU","degree":"B.Tech","branch":"CSE","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-12"}',
      'completion');
    raise exception 'FAIL 1: the registration step accepted an unlisted email';
  exception when insufficient_privilege then
    if sqlerrm not like 'registration_not_allowed:%' then raise exception 'FAIL 1: wrong error %', sqlerrm; end if;
  end;
end $$;

-- 2. completion after Google sign-in, as the signed-in person
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8023-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  begin
    perform public.complete_my_registration('{"full_name":"Google Outsider","mobile":"9000002302","date_of_birth":"2004-05-10","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"2nd year","graduation_year":2028,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-02"}');
    raise exception 'FAIL 2: an unlisted Google account completed its registration';
  exception when insufficient_privilege then
    if sqlerrm not like 'registration_not_allowed:%' then raise exception 'FAIL 2: wrong error %', sqlerrm; end if;
  end;
end $$;
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8023-000000000003","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if public.complete_my_registration('{"full_name":"Google Listed","mobile":"9000002303","date_of_birth":"2004-05-10","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"2nd year","graduation_year":2028,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-03"}') <> 'saved' then
    raise exception 'FAIL 2: a listed Google account could not complete its registration';
  end if;
end $$;
reset role;

-- 3 + 4. register page, as an anonymous visitor
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
do $$
declare r text;
begin
  if public.registration_email_allowed('al-listed@example.test') is distinct from true
     or public.registration_email_allowed('  AL-LISTED@example.TEST ') is distinct from true then
    raise exception 'FAIL 3: a listed email was not recognised';
  end if;
  if public.registration_email_allowed('al-stranger@example.test') is distinct from false
     or public.registration_email_allowed('not an email') is distinct from false then
    raise exception 'FAIL 3: an unlisted email or junk was accepted';
  end if;

  r := public.submit_registration_application('Al-Stranger@example.test',
    '{"full_name":"Stranger S","mobile":"9000002399","date_of_birth":"2004-05-10","city":"Chennai","college":"IIT","degree":"B.Tech","branch":"ME","year_of_study":"4th year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-99","password":"never-store-me"}');
  if r <> 'pending' then raise exception 'FAIL 4: application returned %', r; end if;
  r := public.submit_registration_application('al-stranger@example.test',
    '{"full_name":"Stranger S","mobile":"9000002399","date_of_birth":"2004-05-10","city":"Chennai","college":"IIT","degree":"B.Tech","branch":"ME","year_of_study":"4th year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-99"}');
  if r <> 'pending' then raise exception 'FAIL 4: repeat returned %', r; end if;
  if public.submit_registration_application('al-listed@example.test',
    '{"full_name":"Listed L","mobile":"9000002311","date_of_birth":"2004-05-10","city":"Hyderabad","college":"JNTU","degree":"B.Tech","branch":"CSE","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-11"}') <> 'allowed' then
    raise exception 'FAIL 4: a listed email must not create an application';
  end if;
  begin
    perform public.submit_registration_application('al-bad@example.test', '{"full_name":"","mobile":"1"}');
    raise exception 'FAIL 4: invalid details were accepted';
  exception when invalid_parameter_value then null;
  end;
  -- 5. the tables are not readable
  begin
    perform count(*) from private.registration_applications;
    raise exception 'FAIL 5: applications readable by a visitor';
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from private.registration_allowlist;
    raise exception 'FAIL 5: the list is readable by a visitor';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_list_registration_applications();
    raise exception 'FAIL 5: a visitor can list applications';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

do $$
begin
  if (select count(*) from private.registration_applications where email = 'al-stranger@example.test') <> 1 then
    raise exception 'FAIL 4: expected exactly one application';
  end if;
  if exists (select 1 from private.registration_applications where details ? 'password' or details::text like '%never-store-me%') then
    raise exception 'FAIL 4: a password was stored';
  end if;
  if exists (select 1 from private.registration_applications where email = 'al-listed@example.test') then
    raise exception 'FAIL 4: an application was stored for a listed email';
  end if;
end $$;

-- 6. admin review
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8023-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_id bigint; d jsonb; r text;
begin
  select a.id into v_id from public.admin_list_registration_applications() a where a.email = 'al-stranger@example.test' and a.status = 'pending';
  if v_id is null then raise exception 'FAIL 6: the pending application is not listed for the admin'; end if;
  d := public.admin_get_registration_application(v_id);
  if d ->> 'full_name' <> 'Stranger S' or d -> 'details' ->> 'college' <> 'IIT' or (d ->> 'allowed')::boolean then
    raise exception 'FAIL 6: detail %', d;
  end if;
  r := public.admin_decide_registration_application(v_id, 'approve', 'known student');
  if r <> 'approved' then raise exception 'FAIL 6: approve returned %', r; end if;
  if not (public.admin_get_registration_application(v_id) ->> 'allowed')::boolean then
    raise exception 'FAIL 6: approval did not add the email to the list';
  end if;
  -- take it back: not registered yet → removed from the list again
  r := public.admin_decide_registration_application(v_id, 'reject', null);
  if r <> 'rejected' or (public.admin_get_registration_application(v_id) ->> 'allowed')::boolean then
    raise exception 'FAIL 6: rejecting did not take back the approval';
  end if;
  r := public.admin_decide_registration_application(v_id, 'approve', null);
  begin
    perform public.admin_decide_registration_application(v_id, 'maybe', null);
    raise exception 'FAIL 6: invalid decision accepted';
  exception when invalid_parameter_value then null;
  end;
end $$;
reset role;

-- non-admins cannot decide
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8023-000000000003","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  begin
    perform public.admin_decide_registration_application((select 1::bigint), 'approve', null);
    raise exception 'FAIL 6: a student could decide';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

do $$
begin
  if not exists (select 1 from private.registration_allowlist where email = 'al-stranger@example.test' and source = 'approved') then
    raise exception 'FAIL 6: approved email not on the list';
  end if;
  if (select count(*) from private.admin_audit_log where action in ('registration_approve', 'registration_reject')
        and details ->> 'email' = 'al-stranger@example.test') <> 3 then
    raise exception 'FAIL 6: decisions not in the audit log';
  end if;
end $$;

-- the approved person can now register (email sign-up)
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8023-000000000013', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'al-stranger@example.test',
   '{"full_name":"Stranger S","aiw_registration":{"full_name":"Stranger S","mobile":"9000002399","date_of_birth":"2004-05-10","city":"Chennai","college":"IIT","degree":"B.Tech","branch":"ME","year_of_study":"4th year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"AL-99"}}', now(), now());
do $$
begin
  if not exists (select 1 from public.student_registrations where user_id = '00000000-0000-4000-8023-000000000013') then
    raise exception 'FAIL 6: the approved person could not register';
  end if;
end $$;

-- once registered, a later reject does not take the email off the list
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8023-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_id bigint;
begin
  select a.id into v_id from public.admin_list_registration_applications() a where a.email = 'al-stranger@example.test';
  perform public.admin_decide_registration_application(v_id, 'reject', null);
  if not (public.admin_get_registration_application(v_id) ->> 'allowed')::boolean then
    raise exception 'FAIL 6: a registered student''s email was taken off the list';
  end if;
end $$;
reset role;

do $$ begin raise notice 'ALL REGISTRATION ALLOWLIST CHECKS PASSED'; end $$;

rollback;
