-- =============================================================================
-- 20261216005900 — admins: pass a whole module for a student
-- =============================================================================
-- Requested 16 Dec 2026 (admin → Students → a student → module row): "make any student automatically pass any module".
--
-- Adds:
--   public.admin_pass_student_module(p_user uuid, p_module smallint, p_note text default null)
--     Admins only. For every lesson of the module, in order, for that student:
--       * a quiz lesson: its reading is confirmed and, if the quiz is not passed yet, a passing attempt is recorded
--         (full marks, answers {}: recognisable as "passed by an admin");
--       * every lesson is marked complete.
--     Lessons already done are left as they are. Audited as 'module_pass_by_admin'.
--   The writes are made as a server-side write (no signed-in caller) so the student-facing API guards (release lock,
--   per-student lesson locks) do not apply — the same as SQL Editor maintenance. The curriculum rules still check the
--   student: the previous module must be complete, or this module set to "Open" for the student; this is pre-checked
--   with a clear message. Nothing is written for item_type 'video' ("Online locked" is unaffected).
--   The quiz-pass trigger runs as usual (a student who has submitted the assignment may be put in a jury group).
-- Rollback: supabase/rollback/20261216005900_admin_pass_student_module.down.sql
-- =============================================================================

do $$
begin
  if to_regprocedure('public.admin_pass_student_module(uuid, smallint, text)') is not null then
    raise exception 'pre-check: public.admin_pass_student_module already exists';
  end if;
  if to_regprocedure('private.require_admin()') is null
     or to_regprocedure('private.require_student(uuid)') is null
     or to_regprocedure('private.quiz_passed(uuid, text)') is null
     or to_regprocedure('private.module_opened_for(uuid, smallint)') is null
     or to_regprocedure('private.module_complete(uuid, smallint)') is null
     or to_regprocedure('private.audit(uuid, text, uuid, jsonb)') is null then
    raise exception 'pre-check: a required helper function is missing';
  end if;
end;
$$;

create function public.admin_pass_student_module(p_user uuid, p_module smallint, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin    uuid := private.require_admin();
  v_claims   text := current_setting('request.jwt.claims', true);
  v_sub_set  text := current_setting('request.jwt.claim.sub', true);
  v_s        record;
  v_total    integer;
  v_attempt  integer;
  v_lessons  integer := 0;
  v_quizzes  integer := 0;
  v_count    integer;
begin
  perform private.require_student(p_user);

  if p_module is null or not exists (select 1 from public.course_subtopics s where s.module_id = p_module) then
    raise exception 'not_found: this module has no lessons' using errcode = 'P0002';
  end if;
  if p_module >= 2 and not private.module_opened_for(p_user, p_module)
     and not private.module_complete(p_user, (p_module - 1)::smallint) then
    raise exception 'module_locked: pass Module % for this student first, or set this module to Open for them', p_module - 2
      using errcode = '42501';
  end if;

  -- Server-side write from here (the admin was checked above); restored before returning.
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);

  for v_s in
    select s.id, s.module_id, s.quiz_id, d.module_id as quiz_module, d.pass_mark
      from public.course_subtopics s
      left join private.quiz_definitions d on d.quiz_id = s.quiz_id
     where s.module_id = p_module
     order by s.position
  loop
    if v_s.quiz_id is not null then
      insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
      values (p_user, v_s.module_id, v_s.id || '-reading', 'reading', true)
      on conflict (user_id, lesson_id) do update set is_completed = true
        where not public.lesson_progress.is_completed;

      if not private.quiz_passed(p_user, v_s.quiz_id) then
        if v_s.quiz_module is null then
          raise exception 'not_found: quiz % is not set up', v_s.quiz_id using errcode = 'P0002';
        end if;
        select count(*) into v_total from private.quiz_answer_keys k where k.quiz_id = v_s.quiz_id;
        if v_total = 0 then
          raise exception 'Quiz % has no answer key configured', v_s.quiz_id using errcode = 'P0002';
        end if;
        perform pg_advisory_xact_lock(hashtextextended(p_user::text || ':' || v_s.quiz_id, 0));
        select coalesce(max(qa.attempt_number), 0) + 1 into v_attempt
          from public.quiz_attempts qa where qa.user_id = p_user and qa.quiz_id = v_s.quiz_id;
        insert into public.quiz_attempts (
          user_id, quiz_id, module_id, attempt_number, answers,
          score, total_questions, percentage, pass_mark, passed, client_submission_id
        ) values (
          p_user, v_s.quiz_id, v_s.quiz_module, v_attempt, '{}'::jsonb,
          v_total, v_total, 100, v_s.pass_mark,
          case when v_s.pass_mark is null then null else true end,
          gen_random_uuid()
        );
        v_quizzes := v_quizzes + 1;
      end if;
    end if;

    insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
    values (p_user, v_s.module_id, v_s.id, 'reading', true)
    on conflict (user_id, lesson_id) do update set is_completed = true
      where not public.lesson_progress.is_completed;
    get diagnostics v_count = row_count;
    v_lessons := v_lessons + v_count;
  end loop;

  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(v_sub_set, ''), true);

  if not private.module_complete(p_user, p_module) then
    raise exception 'self-check: module % is still not complete for this student', p_module - 1;
  end if;

  perform private.audit(v_admin, 'module_pass_by_admin', p_user, jsonb_build_object(
    'module_id', p_module, 'lessons_completed', v_lessons, 'quizzes_passed', v_quizzes, 'note', nullif(btrim(p_note), '')));

  return jsonb_build_object('module_id', p_module, 'lessons_completed', v_lessons, 'quizzes_passed', v_quizzes);
end;
$$;
revoke all on function public.admin_pass_student_module(uuid, smallint, text) from public, anon, authenticated;
grant execute on function public.admin_pass_student_module(uuid, smallint, text) to authenticated;

-- Self-check
do $$
begin
  if not has_function_privilege('authenticated', 'public.admin_pass_student_module(uuid, smallint, text)', 'execute')
     or has_function_privilege('anon', 'public.admin_pass_student_module(uuid, smallint, text)', 'execute') then
    raise exception 'self-check: wrong privileges on public.admin_pass_student_module';
  end if;
end;
$$;
