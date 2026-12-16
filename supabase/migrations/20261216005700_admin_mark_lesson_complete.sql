-- =============================================================================
-- 20261216005700 — admins (student view): "Mark as complete" on any lesson
-- =============================================================================
-- Requested 16 Dec 2026: an admin in the student view can mark a lesson complete without going through it —
-- slides without paging through, reading without confirming, a quiz without taking it.
--
-- Adds:
--   public.admin_complete_my_lesson(text)   admins only, for THEIR OWN account:
--     * quiz lesson: confirms its reading and, if the quiz is not passed yet, records a passing attempt
--       (full marks, answers {}), then marks the lesson done;
--     * any other lesson: marks it done.
--   Every write goes through the normal lesson_progress / quiz_attempts triggers (for admins every module with
--   content is already open, 20261207003700). Nothing changes for students: the function refuses anyone who is
--   not an admin. Audited as 'lesson_admin_self_complete'.
-- Rollback: supabase/rollback/20261216005700_admin_mark_lesson_complete.down.sql
-- =============================================================================

do $$
begin
  if to_regprocedure('public.admin_complete_my_lesson(text)') is not null then
    raise exception 'pre-check: public.admin_complete_my_lesson(text) already exists';
  end if;
  if to_regprocedure('private.require_admin()') is null
     or to_regprocedure('private.quiz_passed(uuid, text)') is null
     or to_regprocedure('private.audit(uuid, text, uuid, jsonb)') is null then
    raise exception 'pre-check: a required helper function is missing';
  end if;
end;
$$;

create function public.admin_complete_my_lesson(p_lesson text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := private.require_admin();
  v_sub     public.course_subtopics%rowtype;
  v_quiz    private.quiz_definitions%rowtype;
  v_total   integer;
  v_attempt integer;
  v_quiz_marked boolean := false;
begin
  select * into v_sub from public.course_subtopics s where s.id = p_lesson;
  if not found then
    raise exception 'not_found: no such lesson' using errcode = 'P0002';
  end if;

  if v_sub.quiz_id is not null then
    -- The reading before the quiz.
    insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
    values (v_uid, v_sub.module_id, v_sub.id || '-reading', 'reading', true)
    on conflict (user_id, lesson_id) do update set is_completed = true
      where not public.lesson_progress.is_completed;

    if not private.quiz_passed(v_uid, v_sub.quiz_id) then
      select * into v_quiz from private.quiz_definitions d where d.quiz_id = v_sub.quiz_id;
      if not found then
        raise exception 'not_found: quiz % is not set up', v_sub.quiz_id using errcode = 'P0002';
      end if;
      select count(*) into v_total from private.quiz_answer_keys k where k.quiz_id = v_sub.quiz_id;
      if v_total = 0 then
        raise exception 'Quiz % has no answer key configured', v_sub.quiz_id using errcode = 'P0002';
      end if;

      -- Same lock as submit_quiz_attempt (attempt numbering).
      perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':' || v_sub.quiz_id, 0));
      select coalesce(max(qa.attempt_number), 0) + 1 into v_attempt
        from public.quiz_attempts qa
       where qa.user_id = v_uid and qa.quiz_id = v_sub.quiz_id;

      insert into public.quiz_attempts (
        user_id, quiz_id, module_id, attempt_number, answers,
        score, total_questions, percentage, pass_mark, passed, client_submission_id
      ) values (
        v_uid, v_sub.quiz_id, v_quiz.module_id, v_attempt, '{}'::jsonb,
        v_total, v_total, 100, v_quiz.pass_mark,
        case when v_quiz.pass_mark is null then null else true end,
        gen_random_uuid()
      );
      v_quiz_marked := true;
    end if;
  end if;

  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
  values (v_uid, v_sub.module_id, v_sub.id, 'reading', true)
  on conflict (user_id, lesson_id) do update set is_completed = true
    where not public.lesson_progress.is_completed;

  perform private.audit(v_uid, 'lesson_admin_self_complete', v_uid, jsonb_build_object(
    'lesson', v_sub.id, 'module_id', v_sub.module_id, 'quiz_marked', v_quiz_marked));

  return jsonb_build_object('lesson', v_sub.id, 'module_id', v_sub.module_id, 'quiz_marked', v_quiz_marked);
end;
$$;
revoke all on function public.admin_complete_my_lesson(text) from public, anon, authenticated;
grant execute on function public.admin_complete_my_lesson(text) to authenticated;

-- Self-check
do $$
begin
  if not has_function_privilege('authenticated', 'public.admin_complete_my_lesson(text)', 'execute')
     or has_function_privilege('anon', 'public.admin_complete_my_lesson(text)', 'execute') then
    raise exception 'self-check: wrong privileges on public.admin_complete_my_lesson(text)';
  end if;
end;
$$;
