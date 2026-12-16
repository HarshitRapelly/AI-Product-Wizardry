-- =============================================================================
-- 20261216006000 — jury presentation: admins group students by hand and schedule the interview
-- =============================================================================
-- Requested 16 Dec 2026 (admin sidebar → "Jury presentation"):
--   * Waiting list = students who submitted the Word file AND completed every lesson (readings, slides, quizzes) from
--     Module 0 up to the assignment's module. Only they are listed.
--   * The admin picks any students from the waiting list (usually 3, but 1 or more is fine), schedules the interview
--     (date and time, duration, venue and/or meeting link, notes) and the students are emailed the details
--     (Edge Function "jury-invite"; email delivery is recorded per student).
--   * Groups stay on the page; the admin can ungroup them (the students go back to the waiting list).
--   * Students are no longer grouped automatically.
--
-- Adds:
--   private.assignment_jury_groups:  interview_at, duration_minutes, venue, meeting_url, notes, scheduled_by, scheduled_at
--   private.assignment_jury_members: email_status, email_sent_at, email_error
--   private.assignment_jury_lessons_left(uuid, text)             lessons still to complete (Module 0 .. assignment module)
--   public.admin_jury_board(text)                                waiting list + groups (admins)
--   public.admin_jury_create_group(text, uuid[], timestamptz, smallint, text, text, text)   group + schedule (audited)
--   public.admin_jury_schedule_group(bigint, timestamptz, smallint, text, text, text)       (re)schedule a group (audited)
--   public.admin_jury_ungroup(bigint, text)                      dissolve a group (audited)
--   public.admin_jury_email_payload(bigint)                      what the email function sends (admins)
--   public.admin_jury_record_emails(bigint, jsonb)               email delivery per student (admins)
-- Changes (pre-checked by md5):
--   private.assignment_jury_eligible   + every lesson complete
--   private.assignment_jury_for        + lessons_left, + interview (date, duration, venue, link, notes) once scheduled;
--                                      admins (student view) also need every lesson complete
-- Removes automatic grouping: triggers assignment_jury_after_submit / assignment_jury_after_quiz are dropped, and
--   admin_sync_jury_groups / admin_move_jury_member are no longer callable (the functions are kept for the rollback).
-- Rollback: supabase/rollback/20261216006000_jury_manual_scheduling.down.sql
-- =============================================================================

-- Pre-check ------------------------------------------------------------------------------------------------------------
do $$
declare
  v record;
begin
  for v in select * from (values
    ('private.assignment_jury_eligible(uuid,text)', '5036c3bc8425faa60508336f1397d1b2'),
    ('private.assignment_jury_for(uuid,text)',      '0f49ab7580095ddf5890a6277b67f3ab')
  ) t(fn, md5) loop
    if to_regprocedure(v.fn) is null then
      raise exception 'pre-check: % is missing', v.fn;
    end if;
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(v.fn)) <> v.md5 then
      raise exception 'pre-check: % is not the version this migration was generated from', v.fn;
    end if;
  end loop;
  if to_regprocedure('public.admin_jury_board(text)') is not null then
    raise exception 'pre-check: public.admin_jury_board already exists';
  end if;
  if (select count(*) from pg_trigger where tgname in ('assignment_jury_after_submit', 'assignment_jury_after_quiz')) <> 2 then
    raise exception 'pre-check: the automatic jury triggers are not both present';
  end if;
end;
$$;

-- 1. Interview schedule and email delivery ----------------------------------------------------------------------------
alter table private.assignment_jury_groups
  add column interview_at     timestamptz,
  add column duration_minutes smallint check (duration_minutes between 5 and 480),
  add column venue            text check (char_length(venue) between 1 and 300),
  add column meeting_url      text check (meeting_url ~ '^https://[^[:space:]]+$' and char_length(meeting_url) <= 500),
  add column notes            text check (char_length(notes) between 1 and 1000),
  add column scheduled_by     uuid references auth.users (id) on delete set null,
  add column scheduled_at     timestamptz;

alter table private.assignment_jury_members
  add column email_status  text check (email_status in ('pending', 'sent', 'test', 'failed')),
  add column email_sent_at timestamptz,
  add column email_error   text check (char_length(email_error) <= 300);

-- 2. Eligibility: every lesson complete as well --------------------------------------------------------------------
create function private.assignment_jury_lessons_left(p_user uuid, p_assignment text)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from public.course_subtopics s
    join private.assignments a on a.id = p_assignment
   where s.module_id between 1 and a.module_id
     and not private.subtopic_done(p_user, s.id, s.quiz_id);
$$;
comment on function private.assignment_jury_lessons_left(uuid, text) is
  'Lessons (readings, slides, quiz lessons) from Module 0 up to the assignment''s module the student has not completed yet.';
revoke all on function private.assignment_jury_lessons_left(uuid, text) from public, anon, authenticated;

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
                      where not private.quiz_passed(p_user, q.quiz_id))
     and private.assignment_jury_lessons_left(p_user, p_assignment) = 0;   -- 20261216006000
$$;
comment on function private.assignment_jury_eligible(uuid, text) is
  'Eligible for the jury presentation: registered student (not admin, not suspended), active Word submission, every required quiz passed and every lesson complete (20261216006000).';

-- 3. Student view: + lessons_left, + interview ------------------------------------------------------------------------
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
    select m.group_id, gr.group_no, gr.interview_at, gr.duration_minutes, gr.venue, gr.meeting_url, gr.notes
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
    'lessons_left', private.assignment_jury_lessons_left(p_user, p_assignment),
    'eligible', exists (select 1 from g) or private.assignment_jury_eligible(p_user, p_assignment)
                -- 20261216005600: an admin in the student view who submitted and finished everything sees the waiting list.
                or (private.is_admin(p_user) and exists (select 1 from q) and not exists (select 1 from q where not q.passed)
                    and private.assignment_jury_lessons_left(p_user, p_assignment) = 0
                    and exists (select 1 from private.submitted_assignments s
                                 where s.assignment_id = p_assignment and s.user_id = p_user and s.reopened_at is null)),
    'group_no', (select g.group_no from g),
    'groupmates', coalesce((select jsonb_agg(p.full_name order by lower(p.full_name))
                              from g
                              join private.assignment_jury_members o on o.group_id = g.group_id and o.user_id <> p_user
                              join public.profiles p on p.id = o.user_id), '[]'::jsonb),
    'interview', (select jsonb_build_object('at', g.interview_at, 'duration_minutes', g.duration_minutes,
                                            'venue', g.venue, 'meeting_url', g.meeting_url, 'notes', g.notes)
                    from g where g.interview_at is not null));
$$;

-- 4. No automatic grouping any more -------------------------------------------------------------------------------------
drop trigger assignment_jury_after_submit on private.submitted_assignments;
drop trigger assignment_jury_after_quiz on public.quiz_attempts;
revoke execute on function public.admin_sync_jury_groups(text) from authenticated;
revoke execute on function public.admin_move_jury_member(text, uuid, integer, text) from authenticated;

-- 5. Admins: the board ---------------------------------------------------------------------------------------------------
create function public.admin_jury_board(p_assignment text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  a private.assignments%rowtype;
begin
  perform private.require_admin();
  select * into a from private.assignments where id = p_assignment;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return (
    with sub as (
      select s.user_id, s.submitted_at
        from private.submitted_assignments s
       where s.assignment_id = p_assignment and s.reopened_at is null and not private.is_admin(s.user_id)
    ), st as (
      select sub.user_id, sub.submitted_at, p.full_name, p.email, r.student_code, r.college,
             exists (select 1 from private.assignment_jury_members m where m.assignment_id = p_assignment and m.user_id = sub.user_id) as grouped,
             private.assignment_jury_eligible(sub.user_id, p_assignment) as eligible
        from sub
        join public.profiles p on p.id = sub.user_id
        left join public.student_registrations r on r.user_id = sub.user_id
    )
    select jsonb_build_object(
      'assignment', jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'status', a.status),
      'waiting', coalesce((
        select jsonb_agg(jsonb_build_object('user_id', st.user_id, 'full_name', st.full_name, 'email', st.email,
                                            'student_code', st.student_code, 'college', st.college, 'submitted_at', st.submitted_at)
                         order by st.submitted_at)
          from st where st.eligible and not st.grouped), '[]'::jsonb),
      'groups', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', g.id, 'group_no', g.group_no, 'interview_at', g.interview_at, 'duration_minutes', g.duration_minutes,
                 'venue', g.venue, 'meeting_url', g.meeting_url, 'notes', g.notes, 'scheduled_at', g.scheduled_at,
                 'members', coalesce((
                   select jsonb_agg(jsonb_build_object(
                            'user_id', m.user_id, 'full_name', p.full_name, 'email', p.email,
                            'student_code', (select r.student_code from public.student_registrations r where r.user_id = m.user_id),
                            'email_status', m.email_status, 'email_sent_at', m.email_sent_at, 'email_error', m.email_error)
                          order by lower(p.full_name))
                     from private.assignment_jury_members m join public.profiles p on p.id = m.user_id
                    where m.group_id = g.id), '[]'::jsonb))
               order by g.interview_at nulls first, g.group_no)
          from private.assignment_jury_groups g where g.assignment_id = p_assignment), '[]'::jsonb),
      'in_progress', (select count(*) from st where not st.eligible and not st.grouped),
      'submitted', (select count(*) from st))
  );
end;
$$;
revoke all on function public.admin_jury_board(text) from public, anon, authenticated;
grant execute on function public.admin_jury_board(text) to authenticated;

-- Shared validation of an interview schedule.
create function private.jury_check_schedule(p_at timestamptz, p_duration smallint, p_venue text, p_url text, p_notes text)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_at is null then
    raise exception 'jury_invalid:interview_at' using errcode = '22023';
  end if;
  if p_duration is null or p_duration not between 5 and 480 then
    raise exception 'jury_invalid:duration' using errcode = '22023';
  end if;
  if nullif(btrim(p_venue), '') is null and nullif(btrim(p_url), '') is null then
    raise exception 'jury_invalid:place' using errcode = '22023';
  end if;
  if nullif(btrim(p_url), '') is not null and (btrim(p_url) !~ '^https://[^[:space:]]+$' or char_length(btrim(p_url)) > 500) then
    raise exception 'jury_invalid:meeting_url' using errcode = '22023';
  end if;
  if char_length(btrim(coalesce(p_venue, ''))) > 300 or char_length(btrim(coalesce(p_notes, ''))) > 1000 then
    raise exception 'jury_invalid:too_long' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.jury_check_schedule(timestamptz, smallint, text, text, text) from public, anon, authenticated;

-- 6. Admins: group + schedule --------------------------------------------------------------------------------------------
create function public.admin_jury_create_group(p_assignment text, p_users uuid[], p_interview_at timestamptz,
                                               p_duration smallint, p_venue text, p_meeting_url text, p_notes text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_users uuid[];
  v_u     uuid;
  v_no    integer;
  v_id    bigint;
begin
  if not exists (select 1 from private.assignments where id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  select array_agg(distinct u) into v_users from unnest(p_users) u where u is not null;
  if v_users is null or cardinality(v_users) < 1 or cardinality(v_users) > 10 then
    raise exception 'jury_invalid:group_size' using errcode = '22023';
  end if;
  if p_interview_at <= now() then
    raise exception 'jury_invalid:interview_in_past' using errcode = '22023';
  end if;
  perform private.jury_check_schedule(p_interview_at, p_duration, p_venue, p_meeting_url, p_notes);

  perform pg_advisory_xact_lock(hashtextextended('assignment_jury:' || p_assignment, 0));
  foreach v_u in array v_users loop
    if exists (select 1 from private.assignment_jury_members m where m.assignment_id = p_assignment and m.user_id = v_u) then
      raise exception 'jury_already_grouped' using errcode = '23505';
    end if;
    if not private.assignment_jury_eligible(v_u, p_assignment) then
      raise exception 'jury_not_eligible' using errcode = '22023';
    end if;
  end loop;

  -- Lowest free group number.
  select min(n) into v_no
    from generate_series(1, 9999) n
   where not exists (select 1 from private.assignment_jury_groups g where g.assignment_id = p_assignment and g.group_no = n);

  insert into private.assignment_jury_groups (assignment_id, group_no, interview_at, duration_minutes, venue, meeting_url, notes,
                                              scheduled_by, scheduled_at)
  values (p_assignment, v_no, p_interview_at, p_duration, nullif(btrim(p_venue), ''), nullif(btrim(p_meeting_url), ''),
          nullif(btrim(p_notes), ''), v_admin, now())
  returning id into v_id;

  insert into private.assignment_jury_members (assignment_id, user_id, group_id, assigned_by, email_status)
  select p_assignment, u, v_id, 'admin', 'pending' from unnest(v_users) u;

  perform private.audit(v_admin, 'jury_group_scheduled', null, jsonb_build_object(
    'assignment_id', p_assignment, 'group_no', v_no, 'members', to_jsonb(v_users), 'interview_at', p_interview_at,
    'duration_minutes', p_duration));
  return jsonb_build_object('group_id', v_id, 'group_no', v_no, 'members', cardinality(v_users));
end;
$$;
revoke all on function public.admin_jury_create_group(text, uuid[], timestamptz, smallint, text, text, text) from public, anon, authenticated;
grant execute on function public.admin_jury_create_group(text, uuid[], timestamptz, smallint, text, text, text) to authenticated;

create function public.admin_jury_schedule_group(p_group_id bigint, p_interview_at timestamptz, p_duration smallint,
                                                 p_venue text, p_meeting_url text, p_notes text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  g       private.assignment_jury_groups%rowtype;
begin
  select * into g from private.assignment_jury_groups where id = p_group_id;
  if not found then
    raise exception 'jury_unknown_group' using errcode = '22023';
  end if;
  if p_interview_at <= now() then
    raise exception 'jury_invalid:interview_in_past' using errcode = '22023';
  end if;
  perform private.jury_check_schedule(p_interview_at, p_duration, p_venue, p_meeting_url, p_notes);

  update private.assignment_jury_groups
     set interview_at = p_interview_at, duration_minutes = p_duration, venue = nullif(btrim(p_venue), ''),
         meeting_url = nullif(btrim(p_meeting_url), ''), notes = nullif(btrim(p_notes), ''),
         scheduled_by = v_admin, scheduled_at = now()
   where id = p_group_id;
  update private.assignment_jury_members set email_status = 'pending', email_sent_at = null, email_error = null
   where group_id = p_group_id;

  perform private.audit(v_admin, 'jury_group_scheduled', null, jsonb_build_object(
    'assignment_id', g.assignment_id, 'group_no', g.group_no, 'interview_at', p_interview_at, 'duration_minutes', p_duration,
    'previous_interview_at', g.interview_at));
  return jsonb_build_object('group_id', g.id, 'group_no', g.group_no);
end;
$$;
revoke all on function public.admin_jury_schedule_group(bigint, timestamptz, smallint, text, text, text) from public, anon, authenticated;
grant execute on function public.admin_jury_schedule_group(bigint, timestamptz, smallint, text, text, text) to authenticated;

-- 7. Admins: ungroup ------------------------------------------------------------------------------------------------------
create function public.admin_jury_ungroup(p_group_id bigint, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin   uuid := private.require_admin();
  g         private.assignment_jury_groups%rowtype;
  v_members jsonb;
begin
  select * into g from private.assignment_jury_groups where id = p_group_id;
  if not found then
    raise exception 'jury_unknown_group' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(m.user_id), '[]'::jsonb) into v_members from private.assignment_jury_members m where m.group_id = g.id;
  delete from private.assignment_jury_groups where id = g.id;   -- members go with it (on delete cascade)

  perform private.audit(v_admin, 'jury_group_dissolved', null, jsonb_build_object(
    'assignment_id', g.assignment_id, 'group_no', g.group_no, 'members', v_members, 'interview_at', g.interview_at,
    'note', nullif(btrim(p_note), '')));
  return jsonb_build_object('group_no', g.group_no, 'members', jsonb_array_length(v_members));
end;
$$;
revoke all on function public.admin_jury_ungroup(bigint, text) from public, anon, authenticated;
grant execute on function public.admin_jury_ungroup(bigint, text) to authenticated;

-- 8. Emails (Edge Function "jury-invite", called with the admin's session) ---------------------------------------------
create function public.admin_jury_email_payload(p_group_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  g private.assignment_jury_groups%rowtype;
  a private.assignments%rowtype;
begin
  perform private.require_admin();
  select * into g from private.assignment_jury_groups where id = p_group_id;
  if not found then
    raise exception 'jury_unknown_group' using errcode = '22023';
  end if;
  if g.interview_at is null then
    raise exception 'jury_not_scheduled' using errcode = '22023';
  end if;
  select * into a from private.assignments where id = g.assignment_id;
  return jsonb_build_object(
    'assignment', jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title),
    'group_no', g.group_no, 'interview_at', g.interview_at, 'duration_minutes', g.duration_minutes,
    'venue', g.venue, 'meeting_url', g.meeting_url, 'notes', g.notes,
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'full_name', p.full_name, 'email', p.email)
                                          order by lower(p.full_name))
                           from private.assignment_jury_members m join public.profiles p on p.id = m.user_id
                          where m.group_id = g.id), '[]'::jsonb));
end;
$$;
revoke all on function public.admin_jury_email_payload(bigint) from public, anon, authenticated;
grant execute on function public.admin_jury_email_payload(bigint) to authenticated;

create function public.admin_jury_record_emails(p_group_id bigint, p_results jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  perform private.require_admin();
  if p_results is null or jsonb_typeof(p_results) <> 'array' then
    raise exception 'jury_invalid:results' using errcode = '22023';
  end if;
  update private.assignment_jury_members m
     set email_status  = r.status,
         email_sent_at = case when r.status in ('sent', 'test') then now() else m.email_sent_at end,
         email_error   = case when r.status = 'failed' then left(coalesce(r.error, 'failed'), 300) else null end
    from (select (e ->> 'user_id')::uuid as user_id, e ->> 'status' as status, e ->> 'error' as error
            from jsonb_array_elements(p_results) e) r
   where m.group_id = p_group_id and m.user_id = r.user_id and r.status in ('sent', 'test', 'failed');
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function public.admin_jury_record_emails(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.admin_jury_record_emails(bigint, jsonb) to authenticated;

-- Self-check -------------------------------------------------------------------------------------------------------------
do $$
declare
  f text;
begin
  foreach f in array array['public.admin_jury_board(text)',
                           'public.admin_jury_create_group(text,uuid[],timestamptz,smallint,text,text,text)',
                           'public.admin_jury_schedule_group(bigint,timestamptz,smallint,text,text,text)',
                           'public.admin_jury_ungroup(bigint,text)',
                           'public.admin_jury_email_payload(bigint)',
                           'public.admin_jury_record_emails(bigint,jsonb)'] loop
    if not has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then
      raise exception 'self-check: wrong privileges on %', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'public.admin_sync_jury_groups(text)', 'execute') then
    raise exception 'self-check: automatic grouping is still callable';
  end if;
  if exists (select 1 from pg_trigger where tgname in ('assignment_jury_after_submit', 'assignment_jury_after_quiz')) then
    raise exception 'self-check: an automatic jury trigger is still present';
  end if;
end;
$$;
