-- =============================================================================
-- Rollback of 20261216006000 — back to automatic jury grouping (20261216005500)
-- =============================================================================
-- Refused while any group has an interview scheduled (ungroup them on the Jury presentation page first): the schedule
-- columns are dropped. Unscheduled groups are kept. Restores the 5500 bodies of assignment_jury_eligible /
-- assignment_jury_for (5600 body; md5-checked), the automatic triggers and admin_sync_jury_groups / admin_move_jury_member.
-- =============================================================================

do $$
begin
  if exists (select 1 from private.assignment_jury_groups where interview_at is not null) then
    raise exception 'rollback refused: interviews are scheduled — ungroup them first';
  end if;
end;
$$;

drop function if exists public.admin_jury_record_emails(bigint, jsonb);
drop function if exists public.admin_jury_email_payload(bigint);
drop function if exists public.admin_jury_ungroup(bigint, text);
drop function if exists public.admin_jury_schedule_group(bigint, timestamptz, smallint, text, text, text);
drop function if exists public.admin_jury_create_group(text, uuid[], timestamptz, smallint, text, text, text);
drop function if exists private.jury_check_schedule(timestamptz, smallint, text, text, text);
drop function if exists public.admin_jury_board(text);

create or replace function private.assignment_jury_eligible(p_user uuid, p_assignment text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and exists (select 1 from public.student_registrations r where r.user_id = p_user)
     and not private.is_admin(p_user)
     and not exists (select 1 from public.student_suspensions x where x.user_id = p_user)
     and exists (select 1 from private.submitted_assignments s
                  where s.assignment_id = p_assignment and s.user_id = p_user and s.reopened_at is null)
     and exists (select 1 from private.assignment_jury_quizzes(p_assignment))
     and not exists (select 1 from private.assignment_jury_quizzes(p_assignment) q
                      where not private.quiz_passed(p_user, q.quiz_id));
$$;

comment on function private.assignment_jury_eligible(uuid, text) is
  'Eligible for the jury presentation: registered student (not admin, not suspended), active Word submission, and every required quiz passed.';

create or replace function private.assignment_jury_for(p_user uuid, p_assignment text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with q as (
    select q.*, private.quiz_passed(p_user, q.quiz_id) as passed from private.assignment_jury_quizzes(p_assignment) q
  ), g as (
    select m.group_id, gr.group_no
      from private.assignment_jury_members m join private.assignment_jury_groups gr on gr.id = m.group_id
     where m.assignment_id = p_assignment and m.user_id = p_user
  )
  select jsonb_build_object(
    'submitted', exists (select 1 from private.submitted_assignments s
                          where s.assignment_id = p_assignment and s.user_id = p_user and s.reopened_at is null),
    'quizzes_total', (select count(*) from q),
    'quizzes_passed', (select count(*) from q where q.passed),
    'pending', coalesce((select jsonb_agg(jsonb_build_object('module_number', q.module_number, 'title', q.lesson_title)
                                          order by q.module_id, q.lesson_position)
                           from q where not q.passed), '[]'::jsonb),
    'eligible', exists (select 1 from g) or private.assignment_jury_eligible(p_user, p_assignment)
                or (private.is_admin(p_user) and exists (select 1 from q) and not exists (select 1 from q where not q.passed)
                    and exists (select 1 from private.submitted_assignments s
                                 where s.assignment_id = p_assignment and s.user_id = p_user and s.reopened_at is null)),
    'group_no', (select g.group_no from g),
    'groupmates', coalesce((select jsonb_agg(p.full_name order by lower(p.full_name))
                              from g
                              join private.assignment_jury_members o on o.group_id = g.group_id and o.user_id <> p_user
                              join public.profiles p on p.id = o.user_id), '[]'::jsonb));
$$;


drop function if exists private.assignment_jury_lessons_left(uuid, text);

alter table private.assignment_jury_members
  drop column if exists email_status, drop column if exists email_sent_at, drop column if exists email_error;
alter table private.assignment_jury_groups
  drop column if exists interview_at, drop column if exists duration_minutes, drop column if exists venue,
  drop column if exists meeting_url, drop column if exists notes, drop column if exists scheduled_by,
  drop column if exists scheduled_at;

create trigger assignment_jury_after_submit
  after insert on private.submitted_assignments
  for each row execute function private.assignment_jury_after_submit();

create trigger assignment_jury_after_quiz
  after insert on public.quiz_attempts
  for each row when (new.passed)
  execute function private.assignment_jury_after_quiz();

grant execute on function public.admin_sync_jury_groups(text) to authenticated;
grant execute on function public.admin_move_jury_member(text, uuid, integer, text) to authenticated;

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'private.assignment_jury_eligible(uuid,text)'::regprocedure) <> '5036c3bc8425faa60508336f1397d1b2'
     or (select md5(prosrc) from pg_proc where oid = 'private.assignment_jury_for(uuid,text)'::regprocedure) <> '0f49ab7580095ddf5890a6277b67f3ab' then
    raise exception 'rollback self-check: function bodies not restored exactly';
  end if;
  if (select count(*) from pg_trigger where tgname in ('assignment_jury_after_submit', 'assignment_jury_after_quiz')) <> 2 then
    raise exception 'rollback self-check: automatic triggers not restored';
  end if;
end;
$$;
