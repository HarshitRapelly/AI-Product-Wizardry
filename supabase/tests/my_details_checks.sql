-- =============================================================================
-- 20261209003800 checks — students edit their own details (public.update_my_details)
-- Local / staging databases only.
-- =============================================================================
-- Creates throw-away users inside a transaction, impersonates them like the Data API, then ROLLS BACK.
-- Nothing is persisted. Finishing with the notice "ALL MY DETAILS CHECKS PASSED" means every check passed.
--
-- Users: d1 registered student (edits everything), d2 another registered student (must stay untouched),
--        d3 signed in but not registered (name only), d4 suspended student.
-- =============================================================================

begin;
-- Since 20261130002300 only listed emails can register; the example students use the owner-only test switch
-- (transaction-local; it cannot be set through the API).
select set_config('aiw.registration_allowlist_bypass', 'on', true);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000038' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'my-details-' || n || '@example.test', jsonb_build_object('full_name', 'Details ' || n), now(), now()
  from unnest(array['d1', 'd2', 'd3', 'd4']) n;

do $$
declare base jsonb := jsonb_build_object('full_name', 'Details Student', 'mobile', '9000003801', 'date_of_birth', '2003-03-03',
  'city', 'Kochi', 'college', 'CUSAT', 'college_id_number', 'OLD-ID/7', 'degree', 'BCA', 'branch', 'Apps',
  'year_of_study', '2nd year', 'graduation_year', 2028, 'learning_mode', 'offline', 'preferred_slot', 'Weekday evenings',
  'main_device', 'Laptop', 'agreed_to_code_of_conduct', true);
begin
  perform private.apply_registration('00000000-0000-4000-8000-0000000038d1', base, 'email_signup');
  perform private.apply_registration('00000000-0000-4000-8000-0000000038d2', base || '{"mobile":"9000003802"}', 'email_signup');
  perform private.apply_registration('00000000-0000-4000-8000-0000000038d4', base || '{"mobile":"9000003804"}', 'email_signup');
  insert into public.student_suspensions (user_id, reason) values ('00000000-0000-4000-8000-0000000038d4', 'test');
  if (select count(*) from public.student_registrations where user_id::text like '00000000-0000-4000-8000-0000000038%') <> 3 then
    raise exception 'FAIL: setup registrations not saved';
  end if;
end $$;

create temporary table md_before on commit drop as
select r.*, p.full_name, p.phone from public.student_registrations r join public.profiles p on p.id = r.user_id
 where r.user_id = '00000000-0000-4000-8000-0000000038d2';

-- ===========================================================================
-- A. Privileges (as postgres)
-- ===========================================================================
do $$
begin
  if not has_function_privilege('authenticated', 'public.update_my_details(jsonb)', 'execute')
     or has_function_privilege('anon', 'public.update_my_details(jsonb)', 'execute') then
    raise exception 'FAIL: update_my_details privileges';
  end if;
  if has_table_privilege('authenticated', 'public.student_registrations', 'update') then
    raise exception 'FAIL: student_registrations writable by the API';
  end if;
  if not (select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.update_my_details(jsonb)'::regprocedure) then
    raise exception 'FAIL: update_my_details must be SECURITY DEFINER with an empty search_path';
  end if;
end $$;

-- ===========================================================================
-- B. Registered student d1 edits their own details
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000038d1","role":"authenticated"}', true);
do $$
declare v jsonb; bad jsonb; k text;
begin
  -- the name alone
  v := public.update_my_details('{"full_name":"  Asha Rao  "}');
  if v ->> 'full_name' <> 'Asha Rao' or (select full_name from public.profiles) <> 'Asha Rao' then
    raise exception 'FAIL: name not saved (trimmed): %', v;
  end if;
  if (select college_id_number from public.student_registrations) <> 'OLD-ID/7' then
    raise exception 'FAIL: a name change touched the registration';
  end if;

  -- everything else at once
  v := public.update_my_details(jsonb_build_object(
    'mobile', '98765 43210', 'date_of_birth', '2002-12-31', 'city', ' Hyderabad ', 'college', 'JNTU Hyderabad',
    'college_id_number', '21H51A0501', 'degree', 'Other', 'degree_other', ' B.Des ', 'branch', 'Design',
    'year_of_study', '3rd year', 'graduation_year', '2027'));
  if v ->> 'mobile' <> '9876543210' or v ->> 'date_of_birth' <> '2002-12-31' or v ->> 'city' <> 'Hyderabad'
     or v ->> 'college' <> 'JNTU Hyderabad' or v ->> 'college_id_number' <> '21H51A0501' or v ->> 'degree' <> 'Other'
     or v ->> 'degree_other' <> 'B.Des' or v ->> 'branch' <> 'Design' or v ->> 'year_of_study' <> '3rd year'
     or (v ->> 'graduation_year')::int <> 2027 then
    raise exception 'FAIL: details not saved / returned: %', v;
  end if;
  if (select mobile_number from public.student_registrations) <> '9876543210'
     or (select phone from public.profiles) <> '9876543210' then
    raise exception 'FAIL: mobile not saved to both student_registrations and profiles';
  end if;
  -- graduation year as a JSON number works too
  if (public.update_my_details('{"graduation_year":2028}') ->> 'graduation_year')::int <> 2028 then
    raise exception 'FAIL: numeric graduation year refused';
  end if;
  -- leaving "Other" clears the other-degree text
  v := public.update_my_details('{"degree":"B.Tech"}');
  if v ->> 'degree' <> 'B.Tech' or v -> 'degree_other' <> 'null'::jsonb then
    raise exception 'FAIL: degree_other not cleared when leaving Other: %', v;
  end if;
  -- untouched fields stay as they are
  if (select city from public.student_registrations) <> 'Hyderabad' or (select full_name from public.profiles) <> 'Asha Rao' then
    raise exception 'FAIL: a partial update changed other fields';
  end if;

  -- the college-profile details (20261209003800): WhatsApp, location, college email, semester, section, batch, LinkedIn
  v := public.update_my_details(jsonb_build_object(
    'whatsapp_same_as_mobile', false, 'whatsapp_number', '91234 56789', 'college_location', ' Kapil Kavuri Hub, Hyderabad ',
    'college_email', ' Asha@College.EDU ', 'semester', '6', 'section', 'IB01', 'college_batch', ' KKH Batch -2 ',
    'linkedin_url', 'https://www.linkedin.com/in/asha-rao'));
  if v -> 'whatsapp_same_as_mobile' <> 'false'::jsonb or v ->> 'whatsapp_number' <> '9123456789'
     or v ->> 'college_location' <> 'Kapil Kavuri Hub, Hyderabad' or v ->> 'college_email' <> 'asha@college.edu'
     or (v ->> 'semester')::int <> 6 or v ->> 'section' <> 'IB01' or v ->> 'college_batch' <> 'KKH Batch -2'
     or v ->> 'linkedin_url' <> 'https://www.linkedin.com/in/asha-rao' then
    raise exception 'FAIL: college-profile details not saved / returned: %', v;
  end if;
  if (public.update_my_details('{"semester":7}') ->> 'semester')::int <> 7 then
    raise exception 'FAIL: numeric semester refused';
  end if;
  -- WhatsApp back on the mobile number: the other number is cleared
  v := public.update_my_details('{"whatsapp_same_as_mobile":true}');
  if v -> 'whatsapp_same_as_mobile' <> 'true'::jsonb or v -> 'whatsapp_number' <> 'null'::jsonb then
    raise exception 'FAIL: WhatsApp number not cleared when same as mobile: %', v;
  end if;
  -- optional details can be cleared; registration details cannot
  v := public.update_my_details('{"college_location":"","semester":null,"linkedin_url":null,"section":" "}');
  if v -> 'college_location' <> 'null'::jsonb or v -> 'semester' <> 'null'::jsonb or v -> 'linkedin_url' <> 'null'::jsonb
     or v -> 'section' <> 'null'::jsonb or v ->> 'college_email' <> 'asha@college.edu' then
    raise exception 'FAIL: optional details not cleared (or others touched): %', v;
  end if;

  -- invalid values: refused with the field name, nothing saved
  for k, bad in select * from (values
      ('full_name', '{"full_name":"   "}'::jsonb),
      ('full_name', jsonb_build_object('full_name', repeat('a', 121))),
      ('mobile', '{"mobile":"12345"}'),
      ('mobile', '{"mobile":"5876543210"}'),
      ('date_of_birth', '{"date_of_birth":"2003-02-30"}'),
      ('date_of_birth', jsonb_build_object('date_of_birth', to_char(current_date - interval '10 years', 'YYYY-MM-DD'))),
      ('date_of_birth', '{"date_of_birth":"1900-01-01"}'),
      ('city', '{"city":""}'),
      ('college', jsonb_build_object('college', repeat('c', 161))),
      ('college_id_number', '{"college_id_number":"21h51a0501"}'),
      ('college_id_number', '{"college_id_number":"21H 51A"}'),
      ('college_id_number', '{"college_id_number":"21-H51"}'),
      ('college_id_number', '{"college_id_number":""}'),
      ('college_id_number', jsonb_build_object('college_id_number', repeat('A', 41))),
      ('college_id_number', '{"college_id_number":12345}'),
      ('degree', '{"degree":"PhD"}'),
      ('degree_other', '{"degree":"Other"}'),
      ('degree_other', jsonb_build_object('degree', 'Other', 'degree_other', repeat('d', 81))),
      ('branch', '{"branch":" "}'),
      ('year_of_study', '{"year_of_study":"6th year"}'),
      ('graduation_year', '{"graduation_year":"2023"}'),
      ('graduation_year', '{"graduation_year":"20x8"}'),
      ('whatsapp_number', '{"whatsapp_same_as_mobile":false}'),
      ('whatsapp_number', '{"whatsapp_same_as_mobile":false,"whatsapp_number":"12345"}'),
      ('whatsapp_same_as_mobile', '{"whatsapp_same_as_mobile":"yes"}'),
      ('college_location', jsonb_build_object('college_location', repeat('l', 161))),
      ('college_email', '{"college_email":"not-an-email"}'),
      ('semester', '{"semester":"11"}'),
      ('semester', '{"semester":"x"}'),
      ('semester', '{"semester":0}'),
      ('section', '{"section":"-IB01"}'),
      ('section', jsonb_build_object('section', repeat('S', 21))),
      ('college_batch', jsonb_build_object('college_batch', repeat('b', 61))),
      ('linkedin_url', '{"linkedin_url":"https://example.com/in/asha"}'),
      ('linkedin_url', '{"linkedin_url":"http://www.linkedin.com/in/asha"}'),
      ('linkedin_url', '{"linkedin_url":"https://www.linkedin.com/in/asha?utm_source=share"}'),
      ('email', '{"email":"new@example.test"}'),
      ('learning_mode', '{"learning_mode":"online"}'),
      ('student_code', '{"student_code":"APW-X"}'),
      ('payload', '{}'),
      ('payload', '[]')) t(field, payload) loop
    begin
      perform public.update_my_details(bad);
      raise exception 'FAIL: invalid % accepted: %', k, bad;
    exception when invalid_parameter_value then
      if sqlerrm <> 'invalid_details:' || k then
        raise exception 'FAIL: % refused with the wrong message: %', k, sqlerrm;
      end if;
    end;
  end loop;
  if (select degree from public.student_registrations) <> 'B.Tech' or (select mobile_number from public.student_registrations) <> '9876543210' then
    raise exception 'FAIL: a refused update changed something';
  end if;

  -- still no direct writes to the registration
  begin
    update public.student_registrations set city = 'HACK';
    raise exception 'FAIL: student updated their registration directly';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- C. The other student d2 is untouched; d1 cannot reach them
-- ===========================================================================
do $$
begin
  if exists (select 1 from md_before b join public.student_registrations r on r.user_id = b.user_id
                                       join public.profiles p on p.id = r.user_id
              where (r.city, r.college, r.college_id_number, r.mobile_number, r.degree, r.date_of_birth, p.full_name, p.phone)
                    is distinct from (b.city, b.college, b.college_id_number, b.mobile_number, b.degree, b.date_of_birth, b.full_name, b.phone)) then
    raise exception 'FAIL: another student''s details changed';
  end if;
end $$;

-- ===========================================================================
-- D. Not registered (d3): name only
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000038d3","role":"authenticated"}', true);
do $$
declare v jsonb;
begin
  v := public.update_my_details('{"full_name":"Ravi Kumar"}');
  if v ->> 'full_name' <> 'Ravi Kumar' or v -> 'city' <> 'null'::jsonb then
    raise exception 'FAIL: unregistered name change: %', v;
  end if;
  begin
    perform public.update_my_details('{"city":"Pune"}');
    raise exception 'FAIL: unregistered student saved registration details';
  exception when invalid_parameter_value then
    if sqlerrm not like 'registration_required%' then raise exception 'FAIL: wrong error %', sqlerrm; end if;
  end;
end $$;
reset role;

-- ===========================================================================
-- E. Suspended (d4) and anonymous callers are refused
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000038d4","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.update_my_details('{"full_name":"Changed"}');
    raise exception 'FAIL: suspended student saved details';
  exception when insufficient_privilege then
    if sqlerrm not like 'account_suspended%' then raise exception 'FAIL: wrong error %', sqlerrm; end if;
  end;
end $$;
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
do $$
begin
  begin
    perform public.update_my_details('{"full_name":"Anon"}');
    raise exception 'FAIL: anon called update_my_details';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

do $$
begin
  if (select full_name from public.profiles where id = '00000000-0000-4000-8000-0000000038d4') = 'Changed' then
    raise exception 'FAIL: suspended student''s name changed';
  end if;
  raise notice 'ALL MY DETAILS CHECKS PASSED';
end $$;

rollback;
