-- SUPERSEDED by 20261216006000 (manual groups): run jury_manual_scheduling_checks.sql instead. This suite tests the
-- automatic grouping of 20261216005500 and stops straight away once 20261216006000 is applied.
do $$ begin if to_regprocedure('public.admin_jury_board(text)') is not null then
  raise exception 'SUPERSEDED: automatic jury grouping was replaced by 20261216006000 — run jury_manual_scheduling_checks.sql';
end if; end $$;

-- =============================================================================
-- 20261216005500 checks — assignment jury: eligibility (Word file submitted + every quiz of Module 0..N passed),
--   automatic groups of 3, what students see (group number + groupmates' names only), admin view / move / sync
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Uploads, submissions and quiz attempts are written directly as postgres
-- (no files, no API); students and the admin are impersonated like the Data API for what they can see and call.
-- Registrations are dated 2096 (test-year ID counter). Afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with the notice "ALL JURY CHECKS PASSED" means every check passed.
--
-- Users: d1..d5, d7 students · d6 suspended student · da admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8055-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'jury-' || n || '@example.test', jsonb_build_object('full_name', 'Jury ' || n), now(), now()
  from unnest(array['d1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7', 'da']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8055-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000055' || right('0' || i, 2), 'JURY-' || n, '2096-05-01 10:00:00+05:30', '2096-05-01 10:00:00+05:30'
  from unnest(array['d1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8055-0000000000da', 'jury checks');
insert into public.student_suspensions (user_id, reason)
values ('00000000-0000-4000-8055-0000000000d6', 'jury checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;
update private.assignments set due_at = now() + interval '10 days', status = 'published' where id = 'm1-assignment';
-- Start from no groups and no submissions (staging may have some); rolled back.
delete from private.assignment_jury_groups where assignment_id = 'm1-assignment';
delete from private.submitted_assignments where assignment_id = 'm1-assignment';

-- Test helpers (temp, rolled back): pass quizzes and submit the Word file directly.
create function pg_temp.pass_quizzes(p_user uuid, p_skip integer default 0, p_failed_last boolean default false)
returns void language plpgsql as $$
declare q record; n integer := 0; total integer;
begin
  select count(*) into total from private.assignment_jury_quizzes('m1-assignment');
  for q in select j.quiz_id, j.module_id, coalesce(d.pass_mark, 70) as pm
             from private.assignment_jury_quizzes('m1-assignment') j
             join private.quiz_definitions d on d.quiz_id = j.quiz_id
            order by j.module_id, j.lesson_position
  loop
    n := n + 1;
    exit when n > total - p_skip;
    insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage,
                                      pass_mark, passed, client_submission_id)
    values (p_user, q.quiz_id, q.module_id,
            coalesce((select max(a.attempt_number) from public.quiz_attempts a where a.user_id = p_user and a.quiz_id = q.quiz_id), 0) + 1,
            '{}', case when p_failed_last and n = total - p_skip then 0 else 10 end, 10,
            case when p_failed_last and n = total - p_skip then 0 else 100 end, q.pm,
            not (p_failed_last and n = total - p_skip), gen_random_uuid());
  end loop;
end $$;

create function pg_temp.submit(p_user uuid) returns void language plpgsql as $$
declare v uuid;
begin
  insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, blocking_ok)
  values ('m1-assignment', p_user, p_user::text || '/m1-assignment/upload-01.docx', 'answer.docx', 1000, true)
  returning id into v;
  insert into private.submitted_assignments (assignment_id, user_id, upload_id) values ('m1-assignment', p_user, v);
end $$;

create function pg_temp.grp(p_user uuid) returns integer language sql as $$
  select g.group_no from private.assignment_jury_members m join private.assignment_jury_groups g on g.id = m.group_id
   where m.assignment_id = 'm1-assignment' and m.user_id = p_user;
$$;

-- ===========================================================================
-- A. Structure
-- ===========================================================================
do $$
begin
  if has_table_privilege('authenticated', 'private.assignment_jury_groups', 'select')
     or has_table_privilege('authenticated', 'private.assignment_jury_members', 'select')
     or has_table_privilege('anon', 'private.assignment_jury_members', 'select') then
    raise exception 'FAIL A1: jury tables reachable';
  end if;
  if has_function_privilege('authenticated', 'private.assignment_jury_try_assign(uuid,text)', 'execute')
     or has_function_privilege('authenticated', 'private.assignment_jury_for(uuid,text)', 'execute')
     or has_function_privilege('anon', 'public.admin_assignment_jury(text)', 'execute')
     or has_function_privilege('anon', 'public.admin_move_jury_member(text,uuid,integer,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.admin_sync_jury_groups(text)', 'execute') then
    raise exception 'FAIL A2: function grants';
  end if;
  if (select count(*) from private.assignment_jury_quizzes('m1-assignment')) <> 10
     or (select count(*) from private.assignment_jury_quizzes('m1-assignment') where module_number = 0) <> 1 then
    raise exception 'FAIL A3: expected 10 required quizzes (1 in Module 0, 9 in Module 1)';
  end if;
end $$;

-- ===========================================================================
-- B. Submitted, no quizzes → not eligible; the student sees the pending quizzes
-- ===========================================================================
select pg_temp.submit('00000000-0000-4000-8055-0000000000d1');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8055-0000000000d1","role":"authenticated"}', true);
do $$
declare j jsonb;
begin
  select x -> 'jury' into j from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if j is null then raise exception 'FAIL B1: no jury key'; end if;
  if not (j ->> 'submitted')::boolean or (j ->> 'eligible')::boolean or (j ->> 'quizzes_total')::int <> 10
     or (j ->> 'quizzes_passed')::int <> 0 or jsonb_array_length(j -> 'pending') <> 10 or j ->> 'group_no' is not null then
    raise exception 'FAIL B2: %', j;
  end if;
  if (j -> 'pending' -> 0 ->> 'module_number')::int <> 0 then raise exception 'FAIL B3: Module 0 quiz first'; end if;
  begin
    perform public.admin_assignment_jury('m1-assignment');
    raise exception 'FAIL B4: a student read the jury groups';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d1', 1, null);
    raise exception 'FAIL B5: a student moved someone';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_sync_jury_groups('m1-assignment');
    raise exception 'FAIL B6: a student ran the sync';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);

-- ===========================================================================
-- C. 9 of 10 → still waiting; the 10th → group 1 (quiz trigger)
-- ===========================================================================
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d1', 1);
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d1') is not null then raise exception 'FAIL C1: grouped with 9 of 10'; end if;
end $$;
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d1');  -- re-attempts the first 9 too (harmless) and passes the 10th
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d1') is distinct from 1 then raise exception 'FAIL C2: d1 not in group 1'; end if;
end $$;

-- ===========================================================================
-- D. Quizzes first, then the Word file → grouped on submission (submit trigger); fill to 3, then group 2
-- ===========================================================================
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d2');
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d2') is not null then raise exception 'FAIL D1: grouped without a submission'; end if;
end $$;
select pg_temp.submit('00000000-0000-4000-8055-0000000000d2');
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d3');
select pg_temp.submit('00000000-0000-4000-8055-0000000000d3');
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d4');
select pg_temp.submit('00000000-0000-4000-8055-0000000000d4');
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d2') is distinct from 1
     or pg_temp.grp('00000000-0000-4000-8055-0000000000d3') is distinct from 1
     or pg_temp.grp('00000000-0000-4000-8055-0000000000d4') is distinct from 2 then
    raise exception 'FAIL D2: expected d2, d3 in group 1 and d4 in group 2';
  end if;
end $$;

-- Suspended (d6): everything done, never grouped. Failed last quiz (d5): waiting.
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d6');
select pg_temp.submit('00000000-0000-4000-8055-0000000000d6');
select pg_temp.submit('00000000-0000-4000-8055-0000000000d5');
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d5', 0, true);
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d6') is not null then raise exception 'FAIL D3: suspended student grouped'; end if;
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d5') is not null then raise exception 'FAIL D4: grouped after a failed quiz'; end if;
end $$;

-- ===========================================================================
-- E. What a grouped student sees: group number and groupmates' NAMES only
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8055-0000000000d1","role":"authenticated"}', true);
do $$
declare j jsonb;
begin
  select x -> 'jury' into j from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if not (j ->> 'eligible')::boolean or (j ->> 'group_no')::int <> 1 or (j ->> 'quizzes_passed')::int <> 10
     or jsonb_array_length(j -> 'pending') <> 0 then
    raise exception 'FAIL E1: %', j;
  end if;
  if j -> 'groupmates' <> '["Jury d2", "Jury d3"]'::jsonb then raise exception 'FAIL E2: groupmates %', j -> 'groupmates'; end if;
  if j::text like '%@example.test%' or j::text like '%JURY-%' or j::text like '%9000005%' then
    raise exception 'FAIL E3: more than names shown';
  end if;
end $$;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8055-0000000000d5","role":"authenticated"}', true);
do $$
declare j jsonb;
begin
  select x -> 'jury' into j from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if (j ->> 'eligible')::boolean or (j ->> 'quizzes_passed')::int <> 9 or jsonb_array_length(j -> 'pending') <> 1
     or jsonb_array_length(j -> 'groupmates') <> 0 then
    raise exception 'FAIL E4: %', j;
  end if;
end $$;
reset role;

-- ===========================================================================
-- F. Admin view, moves, sync
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8055-0000000000da","role":"authenticated"}', true);
do $$
declare v jsonb; w jsonb;
begin
  v := public.admin_assignment_jury('m1-assignment');
  if jsonb_array_length(v -> 'groups') <> 2 or jsonb_array_length(v -> 'groups' -> 0 -> 'members') <> 3
     or (v -> 'groups' -> 1 ->> 'group_no')::int <> 2 or (v ->> 'quizzes_total')::int <> 10 then
    raise exception 'FAIL F1: %', v -> 'groups';
  end if;
  select jsonb_agg(x ->> 'full_name' order by x ->> 'full_name') into w from jsonb_array_elements(v -> 'waiting') x
   where x ->> 'full_name' like 'Jury %';
  if w <> '["Jury d5", "Jury d6"]'::jsonb then raise exception 'FAIL F2: waiting %', w; end if;
  if jsonb_array_length(v -> 'eligible_ungrouped') <> 0 then raise exception 'FAIL F3: eligible but ungrouped'; end if;

  -- d3 → group 2; d4 → a new group (3); d3 → group 3 (group 2 is now empty and removed).
  v := public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d3', 2, 'suite');
  if (v ->> 'group_no')::int <> 2 or (v ->> 'from_group')::int <> 1 then raise exception 'FAIL F4: %', v; end if;
  v := public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d4', null, null);
  if (v ->> 'group_no')::int <> 3 then raise exception 'FAIL F5: %', v; end if;
  v := public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d3', 3, null);
  if (v ->> 'group_no')::int <> 3 then raise exception 'FAIL F6: %', v; end if;
  v := public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d3', 3, null);
  if (v ->> 'changed')::boolean then raise exception 'FAIL F7: same group changed something'; end if;
  begin
    perform public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d6', 1, null);
    raise exception 'FAIL F8: moved a student who is not eligible';
  exception when sqlstate '22023' then null; end;
  begin
    perform public.admin_move_jury_member('m1-assignment', '00000000-0000-4000-8055-0000000000d1', 0, null);
    raise exception 'FAIL F9: group 0 accepted';
  exception when sqlstate '22023' then null; end;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if exists (select 1 from private.assignment_jury_groups where assignment_id = 'm1-assignment' and group_no = 2) then
    raise exception 'FAIL F10: empty group 2 kept';
  end if;
  if (select count(*) from private.admin_audit_log where action = 'assignment_jury_move'
        and admin_id = '00000000-0000-4000-8055-0000000000da') <> 3 then
    raise exception 'FAIL F11: moves not audit-logged';
  end if;
  if (select assigned_by from private.assignment_jury_members where user_id = '00000000-0000-4000-8055-0000000000d4') <> 'admin' then
    raise exception 'FAIL F12: assigned_by';
  end if;
end $$;

-- Group 1 (d1, d2) has room again: d5 passes the last quiz → joins group 1.
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d5');
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d5') is distinct from 1 then raise exception 'FAIL F13: d5 not in group 1'; end if;
end $$;

-- A student the triggers missed (d7: triggers off for the insert) is grouped by "Check again".
alter table private.submitted_assignments disable trigger assignment_jury_after_submit;
select pg_temp.pass_quizzes('00000000-0000-4000-8055-0000000000d7');
select pg_temp.submit('00000000-0000-4000-8055-0000000000d7');
alter table private.submitted_assignments enable trigger assignment_jury_after_submit;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8055-0000000000da","role":"authenticated"}', true);
do $$
declare v jsonb;
begin
  v := public.admin_assignment_jury('m1-assignment');
  if not exists (select 1 from jsonb_array_elements(v -> 'eligible_ungrouped') x where x ->> 'full_name' = 'Jury d7') then
    raise exception 'FAIL F14: d7 not listed as eligible but not grouped';
  end if;
  v := public.admin_sync_jury_groups('m1-assignment');
  if (v ->> 'added')::int <> 1 then raise exception 'FAIL F15: %', v; end if;
  v := public.admin_sync_jury_groups('m1-assignment');
  if (v ->> 'added')::int <> 0 then raise exception 'FAIL F16: second sync added %', v; end if;
  -- The admin's own student view: never eligible, never grouped.
  if (select (x -> 'jury' ->> 'eligible')::boolean from jsonb_array_elements(public.my_assignments()) x
       where x ->> 'id' = 'm1-assignment') then
    raise exception 'FAIL F17: admin eligible';
  end if;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if pg_temp.grp('00000000-0000-4000-8055-0000000000d7') is distinct from 3 then raise exception 'FAIL F18: d7 not in group 3'; end if;
  if exists (select 1 from private.assignment_jury_groups g
              where (select count(*) from private.assignment_jury_members m where m.group_id = g.id) > 3) then
    raise exception 'FAIL F19: a group has more than 3';
  end if;
  raise notice 'ALL JURY CHECKS PASSED';
end $$;

rollback;
