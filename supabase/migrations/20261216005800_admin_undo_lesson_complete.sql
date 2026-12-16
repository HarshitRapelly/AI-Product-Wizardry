-- =============================================================================
-- 20261216005800 — admins (student view): "Undo" a completed lesson
-- =============================================================================
-- Requested 16 Dec 2026: an admin in the student view can undo "complete" on any reading or quiz (to test again).
--
-- Adds:
--   public.admin_undo_my_lesson(p_lesson text, p_part text)   admins only, for THEIR OWN account:
--     p_part 'reading': the reading is not done any more
--                       (quiz lesson: its reading confirmation `<id>-reading`; other lessons: the lesson itself).
--     p_part 'quiz':    the quiz and the lesson are not done any more: the admin's attempts on that quiz and the
--                       lesson's completion are removed, so the quiz starts fresh.
--   Rows are deleted (the progress triggers keep completion one-way for everyone, so an update cannot undo it).
--   Students are unaffected: the function refuses anyone who is not an admin. Audited as 'lesson_admin_self_undo'.
-- Rollback: supabase/rollback/20261216005800_admin_undo_lesson_complete.down.sql
-- =============================================================================

do $$
begin
  if to_regprocedure('public.admin_undo_my_lesson(text, text)') is not null then
    raise exception 'pre-check: public.admin_undo_my_lesson(text, text) already exists';
  end if;
  if to_regprocedure('private.require_admin()') is null
     or to_regprocedure('private.audit(uuid, text, uuid, jsonb)') is null then
    raise exception 'pre-check: a required helper function is missing';
  end if;
end;
$$;

create function public.admin_undo_my_lesson(p_lesson text, p_part text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := private.require_admin();
  v_sub      public.course_subtopics%rowtype;
  v_rows     integer := 0;
  v_attempts integer := 0;
begin
  if p_part is null or p_part not in ('reading', 'quiz') then
    raise exception 'invalid_request: part must be reading or quiz' using errcode = '22023';
  end if;

  select * into v_sub from public.course_subtopics s where s.id = p_lesson;
  if not found then
    raise exception 'not_found: no such lesson' using errcode = 'P0002';
  end if;

  if p_part = 'reading' then
    delete from public.lesson_progress lp
     where lp.user_id = v_uid
       and lp.lesson_id = case when v_sub.quiz_id is not null then v_sub.id || '-reading' else v_sub.id end;
    get diagnostics v_rows = row_count;
  else
    if v_sub.quiz_id is null then
      raise exception 'not_found: this lesson has no quiz' using errcode = 'P0002';
    end if;
    -- Same lock as submit_quiz_attempt (attempt numbering).
    perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':' || v_sub.quiz_id, 0));
    delete from public.quiz_attempts qa where qa.user_id = v_uid and qa.quiz_id = v_sub.quiz_id;
    get diagnostics v_attempts = row_count;
    delete from public.lesson_progress lp where lp.user_id = v_uid and lp.lesson_id = v_sub.id;
    get diagnostics v_rows = row_count;
  end if;

  perform private.audit(v_uid, 'lesson_admin_self_undo', v_uid, jsonb_build_object(
    'lesson', v_sub.id, 'module_id', v_sub.module_id, 'part', p_part,
    'progress_rows_removed', v_rows, 'quiz_attempts_removed', v_attempts));

  return jsonb_build_object('lesson', v_sub.id, 'part', p_part,
    'progress_rows_removed', v_rows, 'quiz_attempts_removed', v_attempts);
end;
$$;
revoke all on function public.admin_undo_my_lesson(text, text) from public, anon, authenticated;
grant execute on function public.admin_undo_my_lesson(text, text) to authenticated;

-- Self-check
do $$
begin
  if not has_function_privilege('authenticated', 'public.admin_undo_my_lesson(text, text)', 'execute')
     or has_function_privilege('anon', 'public.admin_undo_my_lesson(text, text)', 'execute') then
    raise exception 'self-check: wrong privileges on public.admin_undo_my_lesson(text, text)';
  end if;
end;
$$;
