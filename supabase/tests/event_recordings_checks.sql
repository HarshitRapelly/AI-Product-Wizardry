-- =============================================================================
-- 20270102008000 checks — guest lecture recording links: admins save them (https only), students read them on
-- published entries of their mode, students cannot write them. Local / staging databases only.
-- =============================================================================
-- Impersonates users like the Data API, inside a transaction that is ROLLED BACK. Registrations are dated 2096
-- (test-year ID counter); afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with the notice "ALL EVENT RECORDING CHECKS PASSED" means every check passed.
--
-- Users: b6 student (offline) · a3 admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8080-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'recordings-' || n || '@example.test', jsonb_build_object('full_name', 'Recordings ' || n), now(), now()
  from unnest(array['b6', 'a3']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8080-0000000000b6'::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000008001', 'REC-b6', '2096-04-01 10:00:00+05:30', '2096-04-01 10:00:00+05:30');
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8080-0000000000a3', 'event recording checks');

do $$
begin
  if has_function_privilege('anon', 'public.admin_save_event(bigint, jsonb)', 'execute')
     or not has_function_privilege('authenticated', 'public.admin_save_event(bigint, jsonb)', 'execute') then
    raise exception 'FAIL A1: grants';
  end if;
  -- the column only takes https links
  begin
    insert into public.cohort_events (title, category, start_at, recording_url) values ('x', 'guest_lecture', now(), 'http://example.com/v');
    raise exception 'FAIL A2: an http link was stored';
  exception when check_violation then null;
  end;
  begin
    insert into public.cohort_events (title, category, start_at, recording_url) values ('x', 'guest_lecture', now(), 'https://example.com/a b');
    raise exception 'FAIL A3: a link with a space was stored';
  exception when check_violation then null;
  end;
end $$;

-- B. Admin a3: create a guest lecture with a recording link, then change and clear it
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8080-0000000000a3","role":"authenticated"}', true);
do $$
declare v public.cohort_events;
begin
  v := public.admin_save_event(null, jsonb_build_object('title', 'Recording checks guest lecture', 'category', 'guest_lecture',
         'start_at', '2096-01-09T05:30:00Z', 'end_at', '2096-01-09T07:30:00Z', 'is_published', true,
         'recording_url', '  https://example.com/recording-1  '));
  if v.recording_url is distinct from 'https://example.com/recording-1' or v.learning_mode <> 'offline' then
    raise exception 'FAIL B1: created %', to_jsonb(v);
  end if;
  perform set_config('test.ev', v.id::text, true);
  -- updating another key keeps the link
  v := public.admin_save_event(v.id, jsonb_build_object('title', 'Recording checks guest lecture (renamed)'));
  if v.recording_url is distinct from 'https://example.com/recording-1' then
    raise exception 'FAIL B2: link lost on an unrelated update';
  end if;
  v := public.admin_save_event(v.id, jsonb_build_object('recording_url', 'https://example.com/recording-2'));
  if v.recording_url is distinct from 'https://example.com/recording-2' then
    raise exception 'FAIL B3: link not changed';
  end if;
  begin
    perform public.admin_save_event(v.id, jsonb_build_object('recording_url', 'javascript:alert(1)'));
    raise exception 'FAIL B4: a non-https link was saved';
  exception when check_violation then null;
  end;
end $$;

-- C. Student b6 reads the link on the published entry and cannot write it
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8080-0000000000b6","role":"authenticated"}', true);
do $$
declare n int;
begin
  if (select recording_url from public.cohort_events where id = current_setting('test.ev')::bigint) is distinct from 'https://example.com/recording-2' then
    raise exception 'FAIL C1: the student cannot read the link';
  end if;
  update public.cohort_events set recording_url = 'https://example.com/evil' where id = current_setting('test.ev')::bigint;
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL C2: the student changed the link'; end if;
exception when insufficient_privilege then null;
end $$;
do $$
begin
  perform public.admin_save_event(current_setting('test.ev')::bigint, jsonb_build_object('recording_url', 'https://example.com/evil'));
  raise exception 'FAIL C3: a student ran admin_save_event';
exception when insufficient_privilege or sqlstate '42501' or sqlstate 'P0001' then
  if sqlerrm like 'FAIL%' then raise; end if;
end $$;

-- D. Admin clears the link (empty string = none yet)
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8080-0000000000a3","role":"authenticated"}', true);
do $$
declare v public.cohort_events;
begin
  v := public.admin_save_event(current_setting('test.ev')::bigint, jsonb_build_object('recording_url', ''));
  if v.recording_url is not null then raise exception 'FAIL D1: link not cleared'; end if;
end $$;

reset role;
do $$
begin
  if not exists (select 1 from private.admin_audit_log l where l.action = 'event_update'
                  and l.details -> 'after' ->> 'recording_url' = 'https://example.com/recording-2') then
    raise exception 'FAIL E1: the recording change is not in the audit log';
  end if;
end $$;
do $$ begin raise notice 'ALL EVENT RECORDING CHECKS PASSED'; end $$;
rollback;
