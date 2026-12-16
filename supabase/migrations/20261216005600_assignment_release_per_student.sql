-- =============================================================================
-- 20261216005600 — release marks per student; admins (student view) can try the whole flow
-- =============================================================================
-- Requested 16 Dec 2026:
--   * Every submission is marked by AI right away (unchanged: the submit trigger queues it and the page asks the
--     marking function to start); the result stays hidden from the student.
--   * Admins release marks PER STUDENT ("Release marks" on the student's submission page): the student then sees
--     their score and report. The existing "Release for everyone" (per assignment) still works.
--   * An admin in the student view can go through everything without limits: no quiz attempt limit (modules and
--     lesson order were already open for admins, 20261207003700), and may submit the assignment to try the jury flow.
--     Admins' test submissions stay out of every student list and count, are never put in a jury group, and an admin
--     can start over (public.admin_reset_my_test_submission).
--
-- Adds:
--   private.submitted_assignments.marks_released_at / marks_released_by     per-student release
--   public.admin_release_submission_marks(text, uuid, boolean, text)        release / hide one student's marks (audited)
--   public.admin_reset_my_test_submission(text)                              admins only: delete their OWN test submission
-- Changes (each from its current body; only the lines named change — pre-checked by md5):
--   public.my_assignments()            result shown when released for everyone OR for this student
--   private.quiz_state(uuid, text)     admins: attempts unlimited, never locked
--   public.submit_assignment(uuid)     admins may submit
--   public.admin_assignment_ai_marks   per-row released / released_at; admins' test submissions left out
--   public.admin_requeue_ai_mark       refused once this student's marks are released
--   private.assignment_jury_for        admins who submitted and passed every quiz see "eligible" (waiting list)
-- Rollback: supabase/rollback/20261216005600_assignment_release_per_student.down.sql
-- =============================================================================

begin;

-- Pre-check: every function below must still be the version this migration was generated from.
do $$
declare
  r record;
begin
  for r in select * from (values
    ('public', 'my_assignments', 'a10b64fbc412163ebb3c4d7d2e70ed18'),
    ('private', 'quiz_state', '540876786eeb5493e3beb19ec25bcd76'),
    ('public', 'submit_assignment', '084353737bac1f80078e108ee0b9a014'),
    ('public', 'admin_assignment_ai_marks', 'c7837e0408125204d7e2141762bfdf63'),
    ('public', 'admin_requeue_ai_mark', 'd7590b1f3e6fdaa3a2cc7d6fec71f027'),
    ('private', 'assignment_jury_for', 'a0e761567c7f55111464e3e2c5685c0d')
  ) v(sch, fn, want) loop
    if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = r.sch and p.proname = r.fn) is distinct from r.want then
      raise exception '%.% is not the expected version; stop and review', r.sch, r.fn;
    end if;
  end loop;
end $$;

-- 1. Per-student release ---------------------------------------------------------------------------------------------
alter table private.submitted_assignments
  add column marks_released_at timestamptz,
  add column marks_released_by uuid;
comment on column private.submitted_assignments.marks_released_at is
  'When an admin released this student''s AI mark and report to them (20261216005600); null = not released for this student (they may still see it when marks are released for the whole assignment).';

-- 2. Release / hide one student's marks -------------------------------------------------------------------------------
create or replace function public.admin_release_submission_marks(p_assignment text, p_user uuid, p_release boolean,
                                                                 p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_note  text := nullif(btrim(coalesce(p_note, '')), '');
  s       private.submitted_assignments%rowtype;
  v_all   boolean;
begin
  perform private.require_student(p_user);
  if p_release is null then
    raise exception 'invalid_request: choose release or hide' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'invalid_request: the note is too long' using errcode = '22023';
  end if;
  select a.marks_released into v_all from private.assignments a where a.id = p_assignment;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  select * into s from private.submitted_assignments x
   where x.assignment_id = p_assignment and x.user_id = p_user and x.reopened_at is null
   for update;
  if not found then
    raise exception 'not_submitted: this student has not submitted' using errcode = '22023';
  end if;
  if p_release then
    if not exists (select 1 from private.assignment_ai_marks m where m.upload_id = s.upload_id and m.status = 'marked') then
      raise exception 'not_marked: the AI has not finished marking this submission yet' using errcode = '22023';
    end if;
    if s.marks_released_at is not null then
      return jsonb_build_object('released', true, 'changed', false, 'released_at', s.marks_released_at);
    end if;
    update private.submitted_assignments set marks_released_at = now(), marks_released_by = v_admin where id = s.id;
  else
    if v_all then
      raise exception 'released_for_all: marks are released for everyone; hide them for everyone first' using errcode = '22023';
    end if;
    if s.marks_released_at is null then
      return jsonb_build_object('released', false, 'changed', false);
    end if;
    update private.submitted_assignments set marks_released_at = null, marks_released_by = null where id = s.id;
  end if;
  perform private.audit(v_admin, 'assignment_marks_release_one', p_user, jsonb_build_object(
    'assignment_id', p_assignment, 'upload_id', s.upload_id, 'released', p_release, 'note', v_note));
  return jsonb_build_object('released', p_release, 'changed', true,
                            'released_at', case when p_release then now() end);
end;
$$;
comment on function public.admin_release_submission_marks(text, uuid, boolean, text) is
  'Admins: show one student''s AI mark and report to them (needs a finished AI marking), or hide it again (not while marks are released for everyone). Audit-logged as assignment_marks_release_one.';
revoke all on function public.admin_release_submission_marks(text, uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.admin_release_submission_marks(text, uuid, boolean, text) to authenticated;

-- 2b. Admins: start the test over ---------------------------------------------------------------------------------------
create or replace function public.admin_reset_my_test_submission(p_assignment text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_n     integer;
begin
  delete from private.submitted_assignments s
   where s.assignment_id = p_assignment and s.user_id = v_admin;
  get diagnostics v_n = row_count;
  return jsonb_build_object('removed', v_n);
end;
$$;
comment on function public.admin_reset_my_test_submission(text) is
  'Admins only, their OWN test submission (student view): removes it so they can submit again. Never touches students.';
revoke all on function public.admin_reset_my_test_submission(text) from public, anon, authenticated;
grant execute on function public.admin_reset_my_test_submission(text) to authenticated;


-- 3. Students: the result shows once released for everyone or for them ------------------------------------------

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
                               where (a.marks_released or s.marks_released_at is not null) and s.assignment_id = a.id and s.user_id = v_uid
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

-- 4. Admins (student view): no quiz attempt limit ---------------------------------------------------------------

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
         case when d.max_attempts is null or p.v or private.is_admin(p_user) then null else greatest(0, d.max_attempts + g.n - u.n) end,
         p.v,
         (d.max_attempts is not null and not p.v and not private.is_admin(p_user) and d.max_attempts + g.n - u.n <= 0)
    from d, u, g, p;
$$;

-- 5. Admins (student view) may submit (to try the jury flow) ----------------------------------------------------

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

-- 6. AI marks overview: per-student release, admins' tests left out ---------------------------------------------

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
                where m.assignment_id = a.id and m.purpose = 'submission' and not private.is_admin(m.user_id)),
    'marks', (select coalesce(jsonb_agg(jsonb_build_object(
                       'user_id', m.user_id, 'upload_id', m.upload_id, 'status', m.status, 'marks', m.marks,
                       'feedback', m.feedback, 'strengths', m.strengths, 'improvements', m.improvements,
                       'rationale', m.rationale, 'flags', m.flags, 'model', m.model, 'prompt_version', m.prompt_version,
                       'input_tokens', m.input_tokens, 'output_tokens', m.output_tokens, 'attempts', m.attempts,
                       'last_error', m.last_error, 'next_attempt_at', m.next_attempt_at, 'marked_at', m.marked_at,
                       'report', m.report,
                       'released', a.marks_released or s.marks_released_at is not null,
                       'released_at', coalesce(s.marks_released_at, case when a.marks_released then a.marks_released_at end))
                       order by m.created_at), '[]'::jsonb)
                from private.assignment_ai_marks m
                join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
               where m.assignment_id = a.id and m.purpose = 'submission' and not private.is_admin(m.user_id)
                 and (p_user is null or m.user_id = p_user)));
end;
$$;

-- 7. "Mark again" refused once the student's marks are released -------------------------------------------------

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
  if exists (select 1 from private.submitted_assignments s where s.upload_id = m.upload_id and s.marks_released_at is not null) then
    raise exception 'marks_released: hide this student''s marks before marking again' using errcode = '22023';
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

-- 8. Jury status: admins who finished everything see the waiting list -------------------------------------------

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

-- 9. Self-check ----------------------------------------------------------------------------------------------------
do $$
begin
  if has_function_privilege('anon', 'public.admin_release_submission_marks(text,uuid,boolean,text)', 'execute')
     or has_function_privilege('anon', 'public.admin_reset_my_test_submission(text)', 'execute')
     or has_table_privilege('authenticated', 'private.submitted_assignments', 'select') then
    raise exception 'self-check: new functions or table reachable';
  end if;
  if pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%(a.marks_released or s.marks_released_at is not null)%'
     or pg_get_functiondef('private.quiz_state(uuid,text)'::regprocedure) not like '%not private.is_admin(p_user)%'
     or pg_get_functiondef('public.submit_assignment(uuid)'::regprocedure) like '%admins_cannot_submit%' then
    raise exception 'self-check: function changes missing';
  end if;
end $$;

commit;
