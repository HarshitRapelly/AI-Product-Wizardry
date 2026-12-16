-- =============================================================================
-- ROLLBACK 20261216005600 — per-student release and admin test flow
-- =============================================================================
-- Restores the six functions exactly as they were before (20261216005500 / 4900 / 4800 / 4300 / 1300), drops the two
-- new functions and the release columns. Refuses while any student's marks are released per student (they would
-- disappear from those students) and while an admin has a test submission (admins cannot have one afterwards).
-- Only with approval.
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from private.submitted_assignments where marks_released_at is not null) then
    raise exception 'refusing: marks are released to some students individually; hide them first';
  end if;
  if exists (select 1 from private.submitted_assignments s where private.is_admin(s.user_id)) then
    raise exception 'refusing: an admin has a test submission; remove it first (admin_reset_my_test_submission)';
  end if;
end $$;

drop function if exists public.admin_release_submission_marks(text, uuid, boolean, text);
drop function if exists public.admin_reset_my_test_submission(text);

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

create or replace function private.quiz_state(p_user uuid, p_quiz text)
returns table (pass_mark smallint, max_attempts smallint, questions integer, attempts_used integer,
               extra_attempts integer, attempts_left integer, passed boolean, locked boolean)
language sql
stable
security definer
set search_path = ''
as $$
  with d as (select q.pass_mark, q.max_attempts, q.attempts_counted_from from private.quiz_definitions q where q.quiz_id = p_quiz),
  u as (select count(*)::integer as n from public.quiz_attempts qa, d
         where qa.user_id = p_user and qa.quiz_id = p_quiz
           and qa.submitted_at >= coalesce(d.attempts_counted_from, '-infinity'::timestamptz)),
  g as (select coalesce((select x.extra_attempts from private.quiz_attempt_grants x
                          where x.user_id = p_user and x.quiz_id = p_quiz), 0)::integer as n),
  p as (select private.quiz_passed(p_user, p_quiz) as v)
  select d.pass_mark, d.max_attempts,
         (select count(*)::integer from private.quiz_answer_keys k where k.quiz_id = p_quiz),
         u.n, g.n,
         case when d.max_attempts is null or p.v then null else greatest(0, d.max_attempts + g.n - u.n) end,
         p.v,
         (d.max_attempts is not null and not p.v and d.max_attempts + g.n - u.n <= 0)
    from d, u, g, p;
$$;

create or replace function public.submit_assignment(p_upload_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := (select auth.uid());
  u       private.assignment_uploads%rowtype;
  v_state text;
  v_id    uuid;
  v_at    timestamptz;
begin
  if v_uid is null then
    raise exception 'You must be signed in' using errcode = '28000';
  end if;
  select * into u from private.assignment_uploads where id = p_upload_id and user_id = v_uid;
  if not found then
    raise exception 'unknown_upload: upload your file first' using errcode = '22023';
  end if;
  if private.is_admin(v_uid) then
    raise exception 'admins_cannot_submit: administrators can try the upload and checks but cannot submit' using errcode = '42501';
  end if;
  -- One student, one assignment at a time.
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':assignment:' || u.assignment_id, 0));
  v_state := private.assignment_state_for(v_uid, u.assignment_id);
  if v_state = 'submitted' then
    raise exception 'already_submitted: you have already submitted this assignment' using errcode = '23505';
  elsif v_state = 'closed' then
    raise exception 'deadline_passed: the deadline for this assignment has passed' using errcode = '42501';
  elsif v_state <> 'open' then
    raise exception 'assignment_unavailable: this assignment is not open for you' using errcode = '42501';
  end if;
  if not u.blocking_ok then
    raise exception 'file_not_accepted: this file is not a readable Word document with typed text' using errcode = '22023';
  end if;
  if exists (select 1 from private.submitted_assignments s where s.upload_id = u.id) then
    raise exception 'already_submitted: this file was submitted before' using errcode = '23505';
  end if;
  insert into private.submitted_assignments (assignment_id, user_id, upload_id, due_at)
  values (u.assignment_id, v_uid, u.id, private.assignment_due_for(v_uid, u.assignment_id))
  returning id, submitted_at into v_id, v_at;
  return jsonb_build_object('submission_id', v_id, 'submitted_at', v_at, 'file_name', u.file_name);
end;
$$;

create or replace function public.admin_assignment_ai_marks(p_assignment text, p_user uuid default null)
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
  return jsonb_build_object(
    'released', a.marks_released,
    'released_at', a.marks_released_at,
    'total_marks', a.total_marks,
    'counts', (select jsonb_build_object(
                        'pending', count(*) filter (where m.status = 'pending'),
                        'marking', count(*) filter (where m.status = 'marking'),
                        'marked', count(*) filter (where m.status = 'marked'),
                        'failed', count(*) filter (where m.status = 'failed'),
                        'average', round(avg(m.marks) filter (where m.status = 'marked'), 2))
                 from private.assignment_ai_marks m
                 join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
                where m.assignment_id = a.id and m.purpose = 'submission'),
    'marks', (select coalesce(jsonb_agg(jsonb_build_object(
                       'user_id', m.user_id, 'upload_id', m.upload_id, 'status', m.status, 'marks', m.marks,
                       'feedback', m.feedback, 'strengths', m.strengths, 'improvements', m.improvements,
                       'rationale', m.rationale, 'flags', m.flags, 'model', m.model, 'prompt_version', m.prompt_version,
                       'input_tokens', m.input_tokens, 'output_tokens', m.output_tokens, 'attempts', m.attempts,
                       'last_error', m.last_error, 'next_attempt_at', m.next_attempt_at, 'marked_at', m.marked_at,
                       'report', m.report)
                       order by m.created_at), '[]'::jsonb)
                from private.assignment_ai_marks m
                join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
               where m.assignment_id = a.id and m.purpose = 'submission'
                 and (p_user is null or m.user_id = p_user)));
end;
$$;

create or replace function public.admin_requeue_ai_mark(p_upload uuid, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_note  text := nullif(btrim(coalesce(p_note, '')), '');
  m       private.assignment_ai_marks%rowtype;
begin
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'invalid_request: the note is too long' using errcode = '22023';
  end if;
  select * into m from private.assignment_ai_marks where upload_id = p_upload and purpose = 'submission' for update;
  if not found then
    raise exception 'unknown_upload' using errcode = '22023';
  end if;
  if (select marks_released from private.assignments where id = m.assignment_id) then
    raise exception 'marks_released: hide the marks from students before marking again' using errcode = '22023';
  end if;
  if m.status = 'marking' then
    raise exception 'busy: this submission is being marked right now' using errcode = '22023';
  end if;
  update private.assignment_ai_marks
     set status = 'pending', attempts = 0, next_attempt_at = now(), claimed_at = null, last_error = null
   where upload_id = p_upload;
  perform private.audit(v_admin, 'assignment_ai_requeue', m.user_id, jsonb_build_object(
    'assignment_id', m.assignment_id, 'upload_id', m.upload_id, 'before_status', m.status,
    'before_marks', m.marks, 'note', v_note));
  return jsonb_build_object('status', 'pending');
end;
$$;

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

alter table private.submitted_assignments
  drop column if exists marks_released_at,
  drop column if exists marks_released_by;

do $$
begin
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'my_assignments') <> 'a10b64fbc412163ebb3c4d7d2e70ed18'
     or (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'private' and p.proname = 'quiz_state') <> '540876786eeb5493e3beb19ec25bcd76' then
    raise exception 'rollback: functions do not match the previous versions';
  end if;
end $$;

commit;
