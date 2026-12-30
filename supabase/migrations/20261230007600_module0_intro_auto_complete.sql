-- =============================================================================
-- 20261230007600 — Module 0: "Program introduction" completed for students who have already started
-- =============================================================================
-- Decided 30 Dec 2026, with the Orientation deck (20261230007500) added to the top of "Program introduction":
--   * a student who has NOT started yet (no progress row, no quiz attempt) goes through Module 0 as usual,
--     including all 24 slides, before "Mark as completed";
--   * a student who HAS started (any lesson progress row, in any module, or any quiz attempt) and has not
--     completed "Program introduction" yet gets it marked completed now, so the new deck does not hold them up.
-- Students who already completed it are not touched. No other lesson, quiz or student row is changed, and
-- nothing is deleted: an existing open row on "Program introduction" (reading position) is only set completed.
--
-- Adds:
--   private.module0_intro_auto_completed     one row per student completed here, with their previous state
--                                            (had a row? last reading position) — used by the rollback.
--   private.module0_intro_auto_complete()    does the above; returns how many students were completed.
--                                            Not callable by students or the API (no grants).
-- Runs once: STOPS if it was applied before. STOPS unless the Orientation deck (20261230007500) is in place.
-- Rollback: supabase/rollback/20261230007600_module0_intro_auto_complete.down.sql
-- =============================================================================

begin;

do $$
begin
  if to_regclass('private.module0_intro_auto_completed') is not null
     or to_regprocedure('private.module0_intro_auto_complete()') is not null then
    raise exception 'PRE-CHECK FAILED: 20261230007600 was already applied';
  end if;
  if not exists (select 1 from public.course_subtopics s
                  where s.id = 'l0-program-introduction' and s.module_id = 1 and s.position = 1 and s.quiz_id is null
                    and s.body -> 0 ->> 'type' = 'slides') then
    raise exception 'PRE-CHECK FAILED: apply 20261230007500 (Orientation deck) first';
  end if;
end $$;

create table private.module0_intro_auto_completed (
  user_id               uuid        primary key references auth.users (id) on delete cascade,
  had_row               boolean     not null,
  prev_last_section_id  text,
  completed_at          timestamptz not null default now()
);
comment on table private.module0_intro_auto_completed is
  '20261230007600: students whose "Program introduction" (l0-program-introduction) was marked completed automatically because they had already started when the Orientation deck was added; previous state kept for the rollback.';
revoke all on table private.module0_intro_auto_completed from public, anon, authenticated;

create function private.module0_intro_auto_complete()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare v_n integer;
begin
  -- started = any lesson progress row (any module) or any quiz attempt; not yet completed the introduction
  insert into private.module0_intro_auto_completed (user_id, had_row, prev_last_section_id)
  select x.u, p.user_id is not null, p.last_section_id
    from (select user_id as u from public.lesson_progress union select user_id from public.quiz_attempts) x
    left join public.lesson_progress p on p.user_id = x.u and p.lesson_id = 'l0-program-introduction'
   where p.is_completed is not true
  on conflict (user_id) do nothing;
  get diagnostics v_n = row_count;

  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
  select a.user_id, 1, 'l0-program-introduction', 'reading', true
    from private.module0_intro_auto_completed a
  on conflict (user_id, lesson_id) do update set is_completed = true
    where not public.lesson_progress.is_completed;
  return v_n;
end;
$$;
revoke all on function private.module0_intro_auto_complete() from public, anon, authenticated;

-- Run it, with self-checks: no other progress row changed or removed; every started student now has the
-- introduction completed; students who had not started have no new row.
do $$
declare
  v_other_before  text := (select md5(coalesce(string_agg(p.id::text || ':' || p.is_completed || ':' || coalesce(p.completed_at::text, ''), ',' order by p.id), ''))
                             from public.lesson_progress p where p.lesson_id <> 'l0-program-introduction');
  v_users_before  bigint := (select count(distinct user_id) from public.lesson_progress);
  v_done_before   bigint := (select count(*) from public.lesson_progress where lesson_id = 'l0-program-introduction' and is_completed);
  v_n             integer;
begin
  v_n := private.module0_intro_auto_complete();
  if (select md5(coalesce(string_agg(p.id::text || ':' || p.is_completed || ':' || coalesce(p.completed_at::text, ''), ',' order by p.id), ''))
        from public.lesson_progress p where p.lesson_id <> 'l0-program-introduction') <> v_other_before then
    raise exception 'SELF-CHECK FAILED: another progress row changed';
  end if;
  if (select count(*) from public.lesson_progress where lesson_id = 'l0-program-introduction' and is_completed) <> v_done_before + v_n
     or (select count(*) from private.module0_intro_auto_completed) <> v_n
     or exists (select 1 from (select user_id as u from public.lesson_progress union select user_id from public.quiz_attempts) x
                 where not exists (select 1 from public.lesson_progress p
                                    where p.user_id = x.u and p.lesson_id = 'l0-program-introduction' and p.is_completed))
     or (select count(distinct user_id) from public.lesson_progress) <> v_users_before
       + (select count(*) from private.module0_intro_auto_completed a
           where not a.had_row and not exists (select 1 from public.lesson_progress p
                                                where p.user_id = a.user_id and p.lesson_id <> 'l0-program-introduction')) then
    raise exception 'SELF-CHECK FAILED: introduction completions not as expected';
  end if;
  raise notice '20261230007600: "Program introduction" completed for % student(s) who had already started', v_n;
end $$;

commit;
