-- =============================================================================
-- 20261231007800 checks — public.admin_my_upload_review: an admin sees their OWN test upload (what was read, the AI
-- marking), never anyone else's; students are refused. Local / staging databases only.
-- =============================================================================
-- Impersonates users like the Data API, inside a transaction that is ROLLED BACK. Registrations are dated 2096
-- (test-year ID counter); afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with the notice "ALL ADMIN MY UPLOAD REVIEW CHECKS PASSED" means every check passed.
--
-- Users: b5 student · a1, a2 admins.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8078-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'my-review-' || n || '@example.test', jsonb_build_object('full_name', 'My Review ' || n), now(), now()
  from unnest(array['b5', 'a1', 'a2']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8078-0000000000b5'::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000007801', 'MYR-b5', '2096-04-01 10:00:00+05:30', '2096-04-01 10:00:00+05:30');
insert into private.admin_users (user_id, note)
values ('00000000-0000-4000-8078-0000000000a1', 'my upload review checks'), ('00000000-0000-4000-8078-0000000000a2', 'my upload review checks');

-- One checked upload each (as the upload function would leave them); a1 and st submit theirs.
insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, words, extracted, checks, blocking_ok)
select 'm1-assignment', ('00000000-0000-4000-8078-0000000000' || n)::uuid,
       '00000000-0000-4000-8078-0000000000' || n || '/m1-assignment/upload-01.docx', 'NxtwaveAIPM_Assignment_1_' || n || '.docx', 2000, 120,
       jsonb_build_object('text', 'Product Name: PlantPal', 'fields', jsonb_build_object('product_name', 'PlantPal ' || n),
                          'table', jsonb_build_object('found', true, 'columns', '{}'::jsonb, 'rows', '[["Idea","x","y","z"]]'::jsonb),
                          'references', jsonb_build_object('found', false, 'text', '', 'entries', '[]'::jsonb), 'links', '[]'::jsonb),
       '[]'::jsonb, true
  from unnest(array['b5', 'a1', 'a2']) n;
select set_config('test.ub5', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8078-0000000000b5'), true),
       set_config('test.ua1', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8078-0000000000a1'), true),
       set_config('test.ua2', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8078-0000000000a2'), true);
insert into private.submitted_assignments (assignment_id, user_id, upload_id, due_at)
select 'm1-assignment', u.user_id, u.id, now() + interval '10 days'
  from private.assignment_uploads u
 where u.user_id in ('00000000-0000-4000-8078-0000000000a1', '00000000-0000-4000-8078-0000000000b5');
-- a1's submission is marked (as the Edge Function would record it).
update private.assignment_ai_marks
   set status = 'marked', marks = 3, feedback = 'Made-up feedback.', rationale = 'Made-up reasoning.', model = 'm',
       prompt_version = 'v', marked_at = now(), attempts = 1,
       report = '{"summary":{"product":"PlantPal","description":"","stages":[],"response_depth":""},"requirements":[],"score_explanation":"x","next_level":"","weaknesses":[],"suggestions":[]}'::jsonb
 where upload_id = current_setting('test.ua1')::uuid;

do $$
begin
  if has_function_privilege('anon', 'public.admin_my_upload_review(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'public.admin_my_upload_review(uuid)', 'execute') then
    raise exception 'FAIL A1: grants';
  end if;
end $$;

-- B. Admin a1: own submitted upload, with its AI marking
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8078-0000000000a1","role":"authenticated"}', true);
do $$
declare v jsonb := public.admin_my_upload_review(current_setting('test.ua1')::uuid);
begin
  if v ->> 'file_name' <> 'NxtwaveAIPM_Assignment_1_a1.docx' or v -> 'extracted' -> 'fields' ->> 'product_name' <> 'PlantPal a1'
     or v ->> 'submitted_at' is null or jsonb_array_length(v -> 'columns') < 1 then
    raise exception 'FAIL B1: upload details %', v - 'extracted';
  end if;
  if v -> 'ai' ->> 'status' <> 'marked' or (v -> 'ai' ->> 'marks')::numeric <> 3 or v -> 'ai' ->> 'rationale' <> 'Made-up reasoning.'
     or (v -> 'ai' ->> 'total_marks')::numeric <> 4 or v -> 'ai' -> 'report' ->> 'score_explanation' <> 'x' then
    raise exception 'FAIL B2: AI marking %', v -> 'ai';
  end if;
  -- another admin's upload and a student's upload are refused
  begin
    perform public.admin_my_upload_review(current_setting('test.ua2')::uuid);
    raise exception 'FAIL B3: another admin''s upload was returned';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.admin_my_upload_review(current_setting('test.ub5')::uuid);
    raise exception 'FAIL B4: a student''s upload was returned';
  exception when sqlstate '22023' then null;
  end;
end $$;
reset role;

-- C. Admin a2: own upload, not submitted, never marked
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8078-0000000000a2","role":"authenticated"}', true);
do $$
declare v jsonb := public.admin_my_upload_review(current_setting('test.ua2')::uuid);
begin
  if v ->> 'submitted_at' is not null or v -> 'ai' <> 'null'::jsonb or v -> 'extracted' -> 'fields' ->> 'product_name' <> 'PlantPal a2' then
    raise exception 'FAIL C1: unsubmitted upload %', v - 'extracted';
  end if;
end $$;
reset role;

-- D. A student is refused, even for their own upload
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8078-0000000000b5","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.admin_my_upload_review(current_setting('test.ub5')::uuid);
    raise exception 'FAIL D1: a student was allowed';
  exception when sqlstate '42501' then null;
  end;
end $$;
reset role;

do $$ begin raise notice 'ALL ADMIN MY UPLOAD REVIEW CHECKS PASSED'; end $$;

rollback;
