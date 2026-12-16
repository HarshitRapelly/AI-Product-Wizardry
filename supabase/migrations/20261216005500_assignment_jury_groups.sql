-- =============================================================================
-- 20261216005500 — assignment jury presentation: eligibility and automatic groups of 3
-- =============================================================================
-- An assignment is complete only after the jury presentation. A student becomes ELIGIBLE for the jury when
--   (1) they have an active submission of the Word file (private.submitted_assignments, not reopened), and
--   (2) they have passed EVERY quiz of Module 0 up to the assignment's module (public.course_subtopics.quiz_id,
--       pass = private.quiz_passed: an attempt at or above the current pass mark), and
--   (3) they are a registered student, not an admin and not suspended.
-- As soon as a student is eligible they are put in a jury group automatically: the lowest-numbered group of the
-- assignment with fewer than 3 members, or a new group. The last group can have 1–2 members until more qualify.
-- Admins see the groups and the waiting students, and can move a student to another (or a new) group. The
-- presentation date is shared later (not stored yet), so every assignment stays "jury pending".
--
-- Adds (all in schema private — the Data API cannot reach them):
--   private.assignment_jury_groups / private.assignment_jury_members   the groups and who is in them
--   private.assignment_jury_quizzes(text)                                the quizzes a student must pass
--   private.assignment_jury_eligible(uuid, text)                         the rule above
--   private.assignment_jury_try_assign(uuid, text)                       puts an eligible student in a group
--   private.assignment_jury_for(uuid, text)                              what the student sees
--   triggers after a submission and after a passed quiz attempt (never block them: a problem is only a warning)
-- Changes:
--   public.my_assignments()      the 20261210004900 body + one 'jury' key (submitted, quiz progress, pending quizzes,
--                                 eligible, group number and groupmates' NAMES only — no email, phone or Student ID)
-- Admin (private.require_admin, audit-logged where something changes):
--   public.admin_assignment_jury(text)                          groups, eligible-but-not-grouped, waiting students
--   public.admin_move_jury_member(text, uuid, integer, text)    move a student (null group = a new group)
--   public.admin_sync_jury_groups(text)                         group every eligible student not in a group yet
-- Backfill: students who are already eligible when this runs are grouped at the end (oldest submission first).
-- Rollback: supabase/rollback/20261216005500_assignment_jury_groups.down.sql
-- =============================================================================

begin;

-- Pre-check: my_assignments() must still be the 20261210004900 version this migration extends.
do $$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'my_assignments') <> 'f74dd2ceb65d0620493a515569df0052' then
    raise exception 'my_assignments() is not the 20261210004900 version; stop and review';
  end if;
end $$;

-- 1. Tables ------------------------------------------------------------------------------------------------------

create table private.assignment_jury_groups (
  id             bigint      generated always as identity primary key,
  assignment_id  text        not null references private.assignments (id) on delete cascade,
  group_no       integer     not null check (group_no between 1 and 9999),
  created_at     timestamptz not null default now(),
  constraint assignment_jury_groups_no_key unique (assignment_id, group_no),
  constraint assignment_jury_groups_id_assignment_key unique (id, assignment_id)
);
comment on table private.assignment_jury_groups is
  'Jury presentation groups per assignment (20261216005500). Filled automatically up to 3 eligible students; admins can move students. Empty groups are removed.';

create table private.assignment_jury_members (
  assignment_id  text        not null,
  user_id        uuid        not null references auth.users (id) on delete cascade,
  group_id       bigint      not null,
  assigned_by    text        not null check (assigned_by in ('auto', 'admin')),
  assigned_at    timestamptz not null default now(),
  primary key (assignment_id, user_id),
  constraint assignment_jury_members_group_fk foreign key (group_id, assignment_id)
    references private.assignment_jury_groups (id, assignment_id) on delete cascade
);
create index assignment_jury_members_group_idx on private.assignment_jury_members (group_id);
comment on table private.assignment_jury_members is
  'Which jury group each eligible student is in (one per assignment). assigned_by: auto = on becoming eligible, admin = moved by an admin.';

alter table private.assignment_jury_groups enable row level security;
alter table private.assignment_jury_members enable row level security;
revoke all on table private.assignment_jury_groups from public, anon, authenticated;
revoke all on table private.assignment_jury_members from public, anon, authenticated;

-- 2. Rules -------------------------------------------------------------------------------------------------------

create or replace function private.assignment_jury_quizzes(p_assignment text)
returns table (quiz_id text, module_id smallint, module_number integer, lesson_id text, lesson_title text, lesson_position smallint)
language sql
stable
security definer
set search_path = ''
as $$
  select s.quiz_id, s.module_id, s.module_id - 1, s.id, s.title, s.position
    from public.course_subtopics s
    join private.assignments a on a.id = p_assignment
   where s.quiz_id is not null
     and s.module_id between 1 and a.module_id
   order by s.module_id, s.position;
$$;
comment on function private.assignment_jury_quizzes(text) is
  'The quizzes a student must pass before the jury presentation: every quiz from Module 0 up to the assignment''s module.';
revoke all on function private.assignment_jury_quizzes(text) from public, anon, authenticated;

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
revoke all on function private.assignment_jury_eligible(uuid, text) from public, anon, authenticated;

-- Puts an eligible student in the lowest-numbered group with fewer than 3 members (or a new group). Returns the
-- student's group number, or null when they are not eligible. One student at a time per assignment (advisory lock),
-- so two students qualifying at the same moment cannot overfill a group.
create or replace function private.assignment_jury_try_assign(p_user uuid, p_assignment text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_group bigint;
  v_no    integer;
begin
  select g.group_no into v_no
    from private.assignment_jury_members m join private.assignment_jury_groups g on g.id = m.group_id
   where m.assignment_id = p_assignment and m.user_id = p_user;
  if found then
    return v_no;
  end if;
  if not private.assignment_jury_eligible(p_user, p_assignment) then
    return null;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('assignment_jury:' || p_assignment, 0));

  select g.group_no into v_no
    from private.assignment_jury_members m join private.assignment_jury_groups g on g.id = m.group_id
   where m.assignment_id = p_assignment and m.user_id = p_user;
  if found then
    return v_no;
  end if;

  select g.id, g.group_no into v_group, v_no
    from private.assignment_jury_groups g
   where g.assignment_id = p_assignment
     and (select count(*) from private.assignment_jury_members m where m.group_id = g.id) < 3
   order by g.group_no
   limit 1;
  if not found then
    insert into private.assignment_jury_groups (assignment_id, group_no)
    values (p_assignment, coalesce((select max(g.group_no) from private.assignment_jury_groups g
                                     where g.assignment_id = p_assignment), 0) + 1)
    returning id, group_no into v_group, v_no;
  end if;

  insert into private.assignment_jury_members (assignment_id, user_id, group_id, assigned_by)
  values (p_assignment, p_user, v_group, 'auto');
  return v_no;
end;
$$;
comment on function private.assignment_jury_try_assign(uuid, text) is
  'Groups an eligible student (lowest group with fewer than 3, else a new group); returns their group number or null when not eligible.';
revoke all on function private.assignment_jury_try_assign(uuid, text) from public, anon, authenticated;

-- What the student sees: their progress towards the jury and, once grouped, the group number and groupmates' names.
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
    'eligible', exists (select 1 from g) or private.assignment_jury_eligible(p_user, p_assignment),
    'group_no', (select g.group_no from g),
    'groupmates', coalesce((select jsonb_agg(p.full_name order by lower(p.full_name))
                              from g
                              join private.assignment_jury_members o on o.group_id = g.group_id and o.user_id <> p_user
                              join public.profiles p on p.id = o.user_id), '[]'::jsonb));
$$;
comment on function private.assignment_jury_for(uuid, text) is
  'The student''s jury status for public.my_assignments(): quiz progress, pending quizzes, eligibility, group number and groupmates'' names (names only).';
revoke all on function private.assignment_jury_for(uuid, text) from public, anon, authenticated;

-- 3. Automatic grouping ------------------------------------------------------------------------------------------
-- Both triggers only ADD a student to a group. Any problem becomes a warning, so a submission or a quiz attempt is
-- never refused because of the jury grouping (an admin can run "Check again" = admin_sync_jury_groups).

create or replace function private.assignment_jury_after_submit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    perform private.assignment_jury_try_assign(new.user_id, new.assignment_id);
  exception when others then
    raise warning 'assignment jury grouping skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
revoke all on function private.assignment_jury_after_submit() from public, anon, authenticated;

create trigger assignment_jury_after_submit
  after insert on private.submitted_assignments
  for each row execute function private.assignment_jury_after_submit();

create or replace function private.assignment_jury_after_quiz()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in select distinct s.assignment_id
             from private.submitted_assignments s
            where s.user_id = new.user_id and s.reopened_at is null
              and not exists (select 1 from private.assignment_jury_members m
                               where m.assignment_id = s.assignment_id and m.user_id = s.user_id)
  loop
    begin
      perform private.assignment_jury_try_assign(new.user_id, r.assignment_id);
    exception when others then
      raise warning 'assignment jury grouping skipped: %', sqlerrm;
    end;
  end loop;
  return null;
end;
$$;
revoke all on function private.assignment_jury_after_quiz() from public, anon, authenticated;

create trigger assignment_jury_after_quiz
  after insert on public.quiz_attempts
  for each row when (new.passed)
  execute function private.assignment_jury_after_quiz();

-- 4. Student view: public.my_assignments() = the 20261210004900 body + 'jury' --------------------------------------

create or replace function public.my_assignments()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'You must be signed in' using errcode = '28000';
  end if;
  if not private.is_registered(v_uid) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(x.item order by x.module_id)
      from (
        select a.module_id,
               case when st.state = 'locked' then
                 jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'state', 'locked',
                                    'due_at', private.assignment_due_for(v_uid, a.id))
               else
                 jsonb_build_object(
                   'id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'task', a.task,
                   'instructions', a.instructions, 'template', a.template, 'file_rules', a.file_rules,
                   'total_marks', a.total_marks,
                   'state', st.state,
                   'draft', a.status = 'draft',
                   'is_admin', private.is_admin(v_uid),
                   'result', (select jsonb_build_object('marks', m.marks, 'total_marks', a.total_marks, 'feedback', m.feedback,
                                                        'strengths', m.strengths, 'improvements', m.improvements,
                                                        'report', m.report, 'marked_at', m.marked_at)
                                from private.submitted_assignments s
                                join private.assignment_ai_marks m on m.upload_id = s.upload_id and m.status = 'marked'
                               where a.marks_released and s.assignment_id = a.id and s.user_id = v_uid
                                 and s.reopened_at is null),
                   'due_at', private.assignment_due_for(v_uid, a.id),
                   'extended', exists (select 1 from private.assignment_extensions e where e.assignment_id = a.id and e.user_id = v_uid),
                   'reopened', exists (select 1 from private.submitted_assignments s
                                        where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is not null),
                   'submission', (select jsonb_build_object('submitted_at', s.submitted_at, 'status', s.status, 'upload_id', u.id,
                                                            'file_name', u.file_name, 'storage_path', u.storage_path,
                                                            'product_type', u.product_type, 'checks', u.checks)
                                    from private.submitted_assignments s
                                    join private.assignment_uploads u on u.id = s.upload_id
                                   where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is null),
                   'latest_upload', (select jsonb_build_object('upload_id', u.id, 'file_name', u.file_name, 'storage_path', u.storage_path,
                                                               'checked_at', u.checked_at, 'product_type', u.product_type,
                                                               'blocking_ok', u.blocking_ok, 'checks', u.checks,
                                                               'pages', u.pages, 'words', u.words,
                                                               'ai_preview', (select jsonb_build_object('status', m.status, 'marks', m.marks,
                                                                                     'total_marks', a.total_marks, 'feedback', m.feedback,
                                                                                     'strengths', m.strengths, 'improvements', m.improvements,
                                                                                     'rationale', m.rationale, 'flags', m.flags,
                                                                                     'marked_at', m.marked_at, 'last_error', m.last_error,
                                                                                     'report', m.report)
                                                                                from private.assignment_ai_marks m
                                                                               where m.upload_id = u.id and m.purpose = 'admin_preview'
                                                                                 and private.is_admin(v_uid)))
                                       from private.assignment_uploads u
                                      where u.assignment_id = a.id and u.user_id = v_uid
                                        and not exists (select 1 from private.submitted_assignments s where s.upload_id = u.id)
                                        and u.checked_at > coalesce((select max(s.reopened_at) from private.submitted_assignments s
                                                                      where s.assignment_id = a.id and s.user_id = v_uid), '-infinity'::timestamptz)
                                      order by u.checked_at desc
                                      limit 1),
                   'next_upload', (select coalesce(max((substring(o.name from 'upload-([0-9]{2})\.(pdf|docx)$'))::int), 0) + 1
                                     from storage.objects o
                                    where o.bucket_id = 'assignment-files' and o.name like v_uid::text || '/' || a.id || '/%'),
                   'max_uploads', 30,
                   'jury', private.assignment_jury_for(v_uid, a.id))
               end as item
          from private.assignments a
          cross join lateral (select private.assignment_state_for(v_uid, a.id) as state) st
         where st.state <> 'not_found'
      ) x), '[]'::jsonb);
end;
$$;
comment on function public.my_assignments() is
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload, the next free upload slot and the jury status (quiz progress, group number, groupmates'' names). Never includes sample answers or marker notes.';

-- 5. Admin -------------------------------------------------------------------------------------------------------

create or replace function public.admin_assignment_jury(p_assignment text)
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
    with req as (
      select q.quiz_id from private.assignment_jury_quizzes(p_assignment) q
    ), st as (
      select r.user_id, p.full_name, r.student_code, s.submitted_at,
             (select count(*) from req where private.quiz_passed(r.user_id, req.quiz_id)) as quizzes_passed,
             exists (select 1 from public.student_suspensions x where x.user_id = r.user_id) as suspended,
             m.group_id
        from public.student_registrations r
        join public.profiles p on p.id = r.user_id
        left join private.submitted_assignments s
               on s.assignment_id = p_assignment and s.user_id = r.user_id and s.reopened_at is null
        left join private.assignment_jury_members m on m.assignment_id = p_assignment and m.user_id = r.user_id
       where not private.is_admin(r.user_id)
    )
    select jsonb_build_object(
      'assignment', jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'status', a.status),
      'quizzes_total', (select count(*) from req),
      'groups', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'group_no', g.group_no,
                 'members', coalesce((select jsonb_agg(jsonb_build_object(
                                               'user_id', m.user_id, 'full_name', p.full_name,
                                               'student_code', (select r.student_code from public.student_registrations r where r.user_id = m.user_id),
                                               'assigned_by', m.assigned_by, 'assigned_at', m.assigned_at,
                                               'submitted', exists (select 1 from private.submitted_assignments s
                                                                     where s.assignment_id = p_assignment and s.user_id = m.user_id
                                                                       and s.reopened_at is null))
                                             order by m.assigned_at, lower(p.full_name))
                                        from private.assignment_jury_members m
                                        join public.profiles p on p.id = m.user_id
                                       where m.group_id = g.id), '[]'::jsonb))
               order by g.group_no)
          from private.assignment_jury_groups g where g.assignment_id = p_assignment), '[]'::jsonb),
      'eligible_ungrouped', coalesce((
        select jsonb_agg(jsonb_build_object('user_id', st.user_id, 'full_name', st.full_name, 'student_code', st.student_code,
                                            'submitted_at', st.submitted_at, 'quizzes_passed', st.quizzes_passed)
                         order by st.submitted_at)
          from st
         where st.group_id is null and st.submitted_at is not null and not st.suspended
           and st.quizzes_passed = (select count(*) from req) and (select count(*) from req) > 0), '[]'::jsonb),
      'waiting', coalesce((
        select jsonb_agg(jsonb_build_object('user_id', st.user_id, 'full_name', st.full_name, 'student_code', st.student_code,
                                            'submitted_at', st.submitted_at, 'quizzes_passed', st.quizzes_passed,
                                            'suspended', st.suspended)
                         order by st.quizzes_passed desc, st.submitted_at)
          from st
         where st.group_id is null and st.submitted_at is not null
           and (st.suspended or st.quizzes_passed < (select count(*) from req) or (select count(*) from req) = 0)), '[]'::jsonb),
      'not_submitted', (select count(*) from st where st.submitted_at is null and st.group_id is null),
      'students', (select count(*) from st))
  );
end;
$$;
comment on function public.admin_assignment_jury(text) is
  'Admins: jury groups of an assignment (members with name and Student ID), eligible students not yet grouped, and submitted students still waiting on quizzes (20261216005500).';
revoke all on function public.admin_assignment_jury(text) from public, anon, authenticated;
grant execute on function public.admin_assignment_jury(text) to authenticated;

create or replace function public.admin_move_jury_member(p_assignment text, p_user uuid, p_group_no integer default null,
                                                        p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_from  integer;
  v_group bigint;
  v_no    integer;
  v_note  text := nullif(left(btrim(coalesce(p_note, '')), 500), '');
begin
  perform private.require_student(p_user);
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  if p_group_no is not null and p_group_no not between 1 and 9999 then
    raise exception 'invalid_group' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('assignment_jury:' || p_assignment, 0));

  select g.group_no into v_from
    from private.assignment_jury_members m join private.assignment_jury_groups g on g.id = m.group_id
   where m.assignment_id = p_assignment and m.user_id = p_user;
  if v_from is null and not private.assignment_jury_eligible(p_user, p_assignment) then
    raise exception 'not_eligible' using errcode = '22023';
  end if;
  if v_from is not null and v_from = p_group_no then
    return jsonb_build_object('changed', false, 'group_no', v_from);
  end if;

  if p_group_no is null then
    insert into private.assignment_jury_groups (assignment_id, group_no)
    values (p_assignment, coalesce((select max(g.group_no) from private.assignment_jury_groups g
                                     where g.assignment_id = p_assignment), 0) + 1)
    returning id, group_no into v_group, v_no;
  else
    select g.id, g.group_no into v_group, v_no
      from private.assignment_jury_groups g where g.assignment_id = p_assignment and g.group_no = p_group_no;
    if not found then
      insert into private.assignment_jury_groups (assignment_id, group_no) values (p_assignment, p_group_no)
      returning id, group_no into v_group, v_no;
    end if;
  end if;

  insert into private.assignment_jury_members (assignment_id, user_id, group_id, assigned_by)
  values (p_assignment, p_user, v_group, 'admin')
  on conflict (assignment_id, user_id) do update
     set group_id = excluded.group_id, assigned_by = 'admin', assigned_at = now();

  delete from private.assignment_jury_groups g
   where g.assignment_id = p_assignment
     and not exists (select 1 from private.assignment_jury_members m where m.group_id = g.id);

  perform private.audit(v_admin, 'assignment_jury_move', p_user,
                        jsonb_build_object('assignment', p_assignment, 'from_group', v_from, 'to_group', v_no, 'note', v_note));
  return jsonb_build_object('changed', true, 'group_no', v_no, 'from_group', v_from);
end;
$$;
comment on function public.admin_move_jury_member(text, uuid, integer, text) is
  'Admins: moves a grouped (or eligible) student to jury group N, or to a new group when N is null. Groups left empty are removed. Audit-logged.';
revoke all on function public.admin_move_jury_member(text, uuid, integer, text) from public, anon, authenticated;
grant execute on function public.admin_move_jury_member(text, uuid, integer, text) to authenticated;

create or replace function public.admin_sync_jury_groups(p_assignment text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  r       record;
  v_added integer := 0;
begin
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  for r in select s.user_id
             from private.submitted_assignments s
            where s.assignment_id = p_assignment and s.reopened_at is null
              and not exists (select 1 from private.assignment_jury_members m
                               where m.assignment_id = p_assignment and m.user_id = s.user_id)
            order by s.submitted_at
  loop
    if private.assignment_jury_try_assign(r.user_id, p_assignment) is not null then
      v_added := v_added + 1;
    end if;
  end loop;
  if v_added > 0 then
    perform private.audit(v_admin, 'assignment_jury_sync', null,
                          jsonb_build_object('assignment', p_assignment, 'added', v_added));
  end if;
  return jsonb_build_object('added', v_added);
end;
$$;
comment on function public.admin_sync_jury_groups(text) is
  'Admins: puts every eligible student who is not in a jury group yet into one (same rule as the automatic grouping). Audit-logged when anyone is added.';
revoke all on function public.admin_sync_jury_groups(text) from public, anon, authenticated;
grant execute on function public.admin_sync_jury_groups(text) to authenticated;

-- 6. Backfill: students already eligible (oldest submission first) ------------------------------------------------
do $$
declare
  r record;
begin
  for r in select s.user_id, s.assignment_id
             from private.submitted_assignments s
            where s.reopened_at is null
            order by s.assignment_id, s.submitted_at
  loop
    perform private.assignment_jury_try_assign(r.user_id, r.assignment_id);
  end loop;
end $$;

-- 7. Self-check ---------------------------------------------------------------------------------------------------
do $$
begin
  if has_table_privilege('authenticated', 'private.assignment_jury_members', 'select')
     or has_table_privilege('authenticated', 'private.assignment_jury_groups', 'select')
     or has_function_privilege('authenticated', 'private.assignment_jury_try_assign(uuid,text)', 'execute')
     or has_function_privilege('anon', 'public.admin_assignment_jury(text)', 'execute') then
    raise exception 'self-check: jury tables or functions reachable';
  end if;
  if exists (select 1 from private.assignment_jury_groups g
              where (select count(*) from private.assignment_jury_members m where m.group_id = g.id) not between 1 and 3) then
    raise exception 'self-check: a jury group is empty or has more than 3';
  end if;
  if exists (select 1 from private.assignment_jury_members m
              where not private.assignment_jury_eligible(m.user_id, m.assignment_id)) then
    raise exception 'self-check: a grouped student is not eligible';
  end if;
  if pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%''jury'', private.assignment_jury_for(v_uid, a.id)%' then
    raise exception 'self-check: my_assignments has no jury key';
  end if;
end $$;

commit;
