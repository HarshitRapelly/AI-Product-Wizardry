-- =============================================================================
-- 20261210004800 — Assignments: AI marking with Gemini (Part A), results hidden from students until released
-- =============================================================================
-- Run AFTER 20261210004700. Single transaction; re-runnable.
--
-- WHY (decided 11 Dec 2026): Part A of each module assignment is marked by AI only (Gemini), never by an admin.
-- Whatever the mark, every student goes on to the jury round (offline interview) — the mark gates nothing.
-- Marking starts by itself as soon as the GEMINI_API_KEY secret exists for the Edge Function "assignment-mark";
-- until then submissions simply wait in the queue. Students see marks only after an admin releases them.
--
-- WHAT IT ADDS
--   private.assignments.marks_released (+ _at)      false = students never see AI marks (default)
--   private.assignment_ai_marks                     one row per marked upload: the queue and the result
--     purpose 'submission'     queued automatically when a student submits (trigger on submitted_assignments)
--     purpose 'admin_preview'  an admin's own upload, marked on request in student view (admins never submit)
--     status pending → marking → marked | failed; retries with back-off; "wait_" errors (no key, rate limit,
--     quota, service down) never use up an attempt
--   Edge Function only (service_role):
--     public.assignment_ai_is_admin(user)                    may this caller use admin modes?
--     public.assignment_ai_request_preview(user, upload)     an admin's preview of their own upload
--     public.assignment_ai_claim(limit, upload, user)        takes due rows (skip locked) with everything to mark
--     public.assignment_ai_record(upload, result, error, …)  saves the mark (must be a level of the marking scheme)
--   Admins (require_admin, audit-logged where they change something):
--     public.admin_assignment_ai_marks(assignment, user)     status, marks, feedback and the AI's reasoning
--     public.admin_set_assignment_marks_release(assignment, released, note)   show / hide marks to students
--     public.admin_requeue_ai_mark(upload, note)             mark again (refused while marks are released)
--   Students: public.my_assignments() adds "result" (mark, feedback, strengths, improvements) only when released.
--   Scheduler: pg_cron job "assignment-marking" every minute → private.assignment_marking_kick(), which calls the
--     Edge Function only when something is due, with the URL and shared secret from Vault (assignment_marking_url,
--     assignment_marking_secret). Without those Vault secrets it does nothing.
--
-- WHAT IS SENT TO GEMINI (by the Edge Function, not by this migration): the assignment text, marking scheme, marker
--   guidance and the three sample answers, plus the student's typed answer as the server read it. Never the student's
--   name, email, file name or user id.
--
-- NOT CHANGED: uploads, checks, submitting, deadlines, extensions, reopening (a reopened submission is marked again
--   after the student submits again), publishing, samples, policies, existing grants.
--
-- ROLLBACK: supabase/rollback/20261210004800_assignment_ai_marking.down.sql
-- VERIFY:   supabase/tests/20261210004800_assignment_ai_marking_readonly_verification.sql
-- =============================================================================

begin;

create extension if not exists pg_cron;
create extension if not exists pg_net;
create extension if not exists supabase_vault;

-- 1. Release switch ---------------------------------------------------------------------------------------------
alter table private.assignments add column if not exists marks_released boolean not null default false;
alter table private.assignments add column if not exists marks_released_at timestamptz;
comment on column private.assignments.marks_released is
  'true = students see their AI mark and feedback on the Assignments page. Changed only by public.admin_set_assignment_marks_release (audit-logged).';

-- 2. Queue and results ------------------------------------------------------------------------------------------
create table if not exists private.assignment_ai_marks (
  upload_id       uuid        primary key references private.assignment_uploads (id) on delete cascade,
  assignment_id   text        not null references private.assignments (id) on delete cascade,
  user_id         uuid        not null references auth.users (id) on delete cascade,
  purpose         text        not null check (purpose in ('submission', 'admin_preview')),
  status          text        not null default 'pending' check (status in ('pending', 'marking', 'marked', 'failed')),
  marks           numeric(5,2) check (marks is null or marks >= 0),
  feedback        text        check (feedback is null or char_length(feedback) <= 3000),
  strengths       jsonb       not null default '[]'::jsonb check (jsonb_typeof(strengths) = 'array'),
  improvements    jsonb       not null default '[]'::jsonb check (jsonb_typeof(improvements) = 'array'),
  rationale       text        check (rationale is null or char_length(rationale) <= 4000),
  flags           jsonb       not null default '{}'::jsonb check (jsonb_typeof(flags) = 'object'),
  model           text        check (model is null or char_length(model) <= 100),
  prompt_version  text        check (prompt_version is null or char_length(prompt_version) <= 40),
  input_tokens    integer     check (input_tokens is null or input_tokens >= 0),
  output_tokens   integer     check (output_tokens is null or output_tokens >= 0),
  attempts        integer     not null default 0 check (attempts >= 0),
  next_attempt_at timestamptz not null default now(),
  claimed_at      timestamptz,
  last_error      text        check (last_error is null or char_length(last_error) <= 200),
  created_at      timestamptz not null default now(),
  marked_at       timestamptz
);
create index if not exists assignment_ai_marks_due_idx on private.assignment_ai_marks (status, next_attempt_at);
create index if not exists assignment_ai_marks_user_idx on private.assignment_ai_marks (assignment_id, user_id);
alter table private.assignment_ai_marks enable row level security;
revoke all on table private.assignment_ai_marks from public, anon, authenticated;
comment on table private.assignment_ai_marks is
  'AI marking (Gemini) of submitted assignments and of admins'' own preview uploads: the queue and the result. Students see marks/feedback only after release (my_assignments); the rationale and flags are for admins only.';

-- 3. Every new submission is queued -----------------------------------------------------------------------------
create or replace function private.assignment_queue_ai_mark()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.assignment_ai_marks (upload_id, assignment_id, user_id, purpose)
  values (new.upload_id, new.assignment_id, new.user_id, 'submission')
  on conflict (upload_id) do nothing;
  return new;
end;
$$;
revoke all on function private.assignment_queue_ai_mark() from public, anon, authenticated;
drop trigger if exists submitted_assignments_queue_ai_mark on private.submitted_assignments;
create trigger submitted_assignments_queue_ai_mark
  after insert on private.submitted_assignments
  for each row execute function private.assignment_queue_ai_mark();

-- Submissions made before this migration (active ones only).
insert into private.assignment_ai_marks (upload_id, assignment_id, user_id, purpose)
select s.upload_id, s.assignment_id, s.user_id, 'submission'
  from private.submitted_assignments s
 where s.reopened_at is null
on conflict (upload_id) do nothing;

-- 4. Edge Function "assignment-mark" (service_role only) ---------------------------------------------------------
create or replace function public.assignment_ai_is_admin(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(private.is_admin(p_user), false);
$$;
revoke all on function public.assignment_ai_is_admin(uuid) from public, anon, authenticated;
grant execute on function public.assignment_ai_is_admin(uuid) to service_role;

create or replace function public.assignment_ai_request_preview(p_user uuid, p_upload uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.assignment_uploads%rowtype;
begin
  if p_user is null or not private.is_admin(p_user) then
    return jsonb_build_object('ok', false, 'reason', 'admin_only');
  end if;
  select * into u from private.assignment_uploads where id = p_upload;
  if not found or u.user_id <> p_user then
    return jsonb_build_object('ok', false, 'reason', 'unknown_upload');
  end if;
  if not u.blocking_ok then
    return jsonb_build_object('ok', false, 'reason', 'file_not_accepted');
  end if;
  insert into private.assignment_ai_marks (upload_id, assignment_id, user_id, purpose)
  values (u.id, u.assignment_id, u.user_id, 'admin_preview')
  on conflict (upload_id) do update
     set status = 'pending', attempts = 0, next_attempt_at = now(), claimed_at = null, last_error = null,
         marks = null, feedback = null, strengths = '[]'::jsonb, improvements = '[]'::jsonb, rationale = null,
         flags = '{}'::jsonb, marked_at = null
   where private.assignment_ai_marks.purpose = 'admin_preview'
     and private.assignment_ai_marks.status <> 'marking';
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.assignment_ai_request_preview(uuid, uuid) from public, anon, authenticated;
grant execute on function public.assignment_ai_request_preview(uuid, uuid) to service_role;

-- Takes up to p_limit due rows (or one given upload / one user's rows) and returns what is needed to mark them.
-- Due: pending and next_attempt_at reached, or stuck in 'marking' for 15 minutes. A submission row is marked only
-- while it is the student's active submission (not reopened).
create or replace function public.assignment_ai_claim(p_limit integer, p_upload uuid default null, p_user uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_out jsonb;
begin
  with due as (
    select m.upload_id
      from private.assignment_ai_marks m
     where (p_upload is null or m.upload_id = p_upload)
       and (p_user is null or m.user_id = p_user)
       and ((m.status = 'pending' and m.next_attempt_at <= now())
            or (m.status = 'marking' and m.claimed_at < now() - interval '15 minutes'))
       and (m.purpose = 'admin_preview'
            or exists (select 1 from private.submitted_assignments s
                        where s.upload_id = m.upload_id and s.reopened_at is null))
     order by m.next_attempt_at, m.created_at
     limit greatest(1, least(coalesce(p_limit, 3), 20))
     for update skip locked
  ), claimed as (
    update private.assignment_ai_marks m
       set status = 'marking', claimed_at = now(), attempts = m.attempts + 1
      from due
     where m.upload_id = due.upload_id
    returning m.upload_id, m.assignment_id, m.purpose, m.attempts
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'upload_id', c.upload_id,
           'purpose', c.purpose,
           'attempt', c.attempts,
           'assignment', jsonb_build_object(
             'id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'task', a.task,
             'instructions', a.instructions, 'template', a.template, 'total_marks', a.total_marks,
             'evaluation_note', a.evaluation_note,
             'rubric', (select coalesce(jsonb_agg(jsonb_build_object('marks', r.marks, 'description', r.description)
                                                  order by r.position), '[]'::jsonb)
                          from private.assignment_rubric_levels r where r.assignment_id = a.id),
             'guide', (select jsonb_build_object('how_to_read', g.how_to_read, 'level_guidance', g.level_guidance, 'notes', g.notes)
                         from private.assignment_marking_guides g where g.assignment_id = a.id),
             'samples', (select coalesce(jsonb_agg(jsonb_build_object(
                                  'level', x.level, 'expected_min', x.expected_min, 'expected_max', x.expected_max,
                                  'alignment_note', x.alignment_note, 'answer', x.answer)
                                  order by array_position(array['weak', 'medium', 'strong'], x.level)), '[]'::jsonb)
                           from private.assignment_samples x where x.assignment_id = a.id)),
           'answer', u.extracted,
           'checks', u.checks)), '[]'::jsonb)
    into v_out
    from claimed c
    join private.assignment_uploads u on u.id = c.upload_id
    join private.assignments a on a.id = c.assignment_id;
  return v_out;
end;
$$;
revoke all on function public.assignment_ai_claim(integer, uuid, uuid) from public, anon, authenticated;
grant execute on function public.assignment_ai_claim(integer, uuid, uuid) to service_role;

-- Saves one result. p_error null = success (p_result must hold a mark that is a level of the marking scheme).
-- p_error 'wait_…' (no key, rate limit, quota, service down): back to pending without using up an attempt.
-- Other errors: back to pending with back-off, or 'failed' after 5 attempts (an admin can queue it again).
create or replace function public.assignment_ai_record(
  p_upload uuid, p_result jsonb, p_error text, p_retry_seconds integer,
  p_model text, p_prompt_version text, p_input_tokens integer, p_output_tokens integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  m        private.assignment_ai_marks%rowtype;
  v_marks  numeric;
  v_err    text := nullif(left(btrim(coalesce(p_error, '')), 200), '');
  v_wait   integer := greatest(30, least(coalesce(p_retry_seconds, 120), 86400));
  v_strs   jsonb;
  v_imps   jsonb;
begin
  select * into m from private.assignment_ai_marks where upload_id = p_upload for update;
  if not found or m.status <> 'marking' then
    return jsonb_build_object('recorded', false, 'reason', 'not_claimed');
  end if;

  if v_err is null then
    begin
      v_marks := (p_result ->> 'marks')::numeric;
    exception when others then
      v_marks := null;
    end;
    if v_marks is null or not exists (select 1 from private.assignment_rubric_levels r
                                        where r.assignment_id = m.assignment_id and r.marks = v_marks)
       or coalesce(btrim(p_result ->> 'feedback'), '') = '' then
      v_err := 'bad_output: mark not on the marking scheme or no feedback';
    end if;
  end if;

  if v_err is null then
    select coalesce(jsonb_agg(left(btrim(e), 400)), '[]'::jsonb) into v_strs
      from (select jsonb_array_elements_text(case when jsonb_typeof(p_result -> 'strengths') = 'array' then p_result -> 'strengths' else '[]'::jsonb end) as e limit 5) t
     where btrim(e) <> '';
    select coalesce(jsonb_agg(left(btrim(e), 400)), '[]'::jsonb) into v_imps
      from (select jsonb_array_elements_text(case when jsonb_typeof(p_result -> 'improvements') = 'array' then p_result -> 'improvements' else '[]'::jsonb end) as e limit 5) t
     where btrim(e) <> '';
    update private.assignment_ai_marks
       set status = 'marked', marks = v_marks,
           feedback = left(btrim(p_result ->> 'feedback'), 3000),
           strengths = v_strs, improvements = v_imps,
           rationale = left(nullif(btrim(coalesce(p_result ->> 'level_reason', '')), ''), 4000),
           flags = jsonb_build_object('answer_contains_instructions',
                                      coalesce(p_result -> 'answer_contains_instructions' = 'true'::jsonb, false)),
           model = left(p_model, 100), prompt_version = left(p_prompt_version, 40),
           input_tokens = p_input_tokens, output_tokens = p_output_tokens,
           marked_at = now(), claimed_at = null, last_error = null
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'marked', 'marks', v_marks);
  end if;

  if left(v_err, 5) = 'wait_' then
    update private.assignment_ai_marks
       set status = 'pending', attempts = greatest(0, attempts - 1), next_attempt_at = now() + make_interval(secs => v_wait),
           claimed_at = null, last_error = v_err
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'pending');
  end if;

  if m.attempts >= 5 then
    update private.assignment_ai_marks
       set status = 'failed', claimed_at = null, last_error = v_err, model = left(p_model, 100)
     where upload_id = p_upload;
    return jsonb_build_object('recorded', true, 'status', 'failed');
  end if;
  update private.assignment_ai_marks
     set status = 'pending', claimed_at = null, last_error = v_err,
         next_attempt_at = now() + make_interval(secs => greatest(v_wait, 60 * power(3, m.attempts - 1)::integer))
   where upload_id = p_upload;
  return jsonb_build_object('recorded', true, 'status', 'pending');
end;
$$;
revoke all on function public.assignment_ai_record(uuid, jsonb, text, integer, text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.assignment_ai_record(uuid, jsonb, text, integer, text, text, integer, integer) to service_role;

-- 5. Admins -------------------------------------------------------------------------------------------------------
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
                       'last_error', m.last_error, 'next_attempt_at', m.next_attempt_at, 'marked_at', m.marked_at)
                       order by m.created_at), '[]'::jsonb)
                from private.assignment_ai_marks m
                join private.submitted_assignments s on s.upload_id = m.upload_id and s.reopened_at is null
               where m.assignment_id = a.id and m.purpose = 'submission'
                 and (p_user is null or m.user_id = p_user)));
end;
$$;
comment on function public.admin_assignment_ai_marks(text, uuid) is
  'ADMINS ONLY: AI marking of the active submissions of one assignment (optionally one student): status, mark, feedback, the AI''s reasoning and flags.';
revoke all on function public.admin_assignment_ai_marks(text, uuid) from public, anon, authenticated;
grant execute on function public.admin_assignment_ai_marks(text, uuid) to authenticated;

create or replace function public.admin_set_assignment_marks_release(p_assignment text, p_released boolean, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_note  text := nullif(btrim(coalesce(p_note, '')), '');
  a       private.assignments%rowtype;
begin
  if p_released is null then
    raise exception 'invalid_request: choose release or hide' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'invalid_request: the note is too long' using errcode = '22023';
  end if;
  select * into a from private.assignments where id = p_assignment for update;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  if a.marks_released = p_released then
    return jsonb_build_object('released', a.marks_released, 'changed', false);
  end if;
  update private.assignments
     set marks_released = p_released, marks_released_at = case when p_released then now() end, updated_at = now()
   where id = a.id;
  perform private.audit(v_admin, 'assignment_marks_release', null, jsonb_build_object(
    'assignment_id', a.id, 'title', a.title, 'module_number', a.module_id - 1,
    'before', a.marks_released, 'after', p_released, 'note', v_note));
  return jsonb_build_object('released', p_released, 'changed', true);
end;
$$;
comment on function public.admin_set_assignment_marks_release(text, boolean, text) is
  'Admins: show the AI marks and feedback of one assignment to students (or hide them again). Audit-logged as assignment_marks_release.';
revoke all on function public.admin_set_assignment_marks_release(text, boolean, text) from public, anon, authenticated;
grant execute on function public.admin_set_assignment_marks_release(text, boolean, text) to authenticated;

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
comment on function public.admin_requeue_ai_mark(uuid, text) is
  'Admins: mark one submission again with AI (e.g. after a failure). Refused while marks are released. Audit-logged as assignment_ai_requeue.';
revoke all on function public.admin_requeue_ai_mark(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_requeue_ai_mark(uuid, text) to authenticated;

-- 6. Students: the released result (and admins' own preview) --------------------------------------------------------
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
                                                        'marked_at', m.marked_at)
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
                                                                                     'marked_at', m.marked_at, 'last_error', m.last_error)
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
                   'max_uploads', 30)
               end as item
          from private.assignments a
          cross join lateral (select private.assignment_state_for(v_uid, a.id) as state) st
         where st.state <> 'not_found'
      ) x), '[]'::jsonb);
end;
$$;
comment on function public.my_assignments() is
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Once an admin releases marks: the AI mark and feedback of the active submission ("result"); admins also get their own AI-marking preview of their latest upload. Never includes the marking scheme (rubric levels, evaluation note), sample answers, marker notes or the AI''s internal reasoning.';
revoke all on function public.my_assignments() from public, anon, authenticated;
grant execute on function public.my_assignments() to authenticated;

-- 7. Scheduler ----------------------------------------------------------------------------------------------------
create or replace function private.assignment_marking_kick()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url    text;
  v_secret text;
begin
  if not exists (select 1 from private.assignment_ai_marks m
                  where (m.status = 'pending' and m.next_attempt_at <= now())
                     or (m.status = 'marking' and m.claimed_at < now() - interval '15 minutes')) then
    return null;   -- nothing due: no call
  end if;
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'assignment_marking_url';
  select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'assignment_marking_secret';
  if v_url is null or v_secret is null then
    return null;   -- not set up in this environment yet
  end if;
  return net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-marking-secret', v_secret),
    body := '{"mode":"queue"}'::jsonb,
    timeout_milliseconds := 10000);
end;
$$;
comment on function private.assignment_marking_kick() is
  'Called every minute by pg_cron job assignment-marking: when AI marking is due, calls the assignment-mark Edge Function (URL and secret from Vault).';
revoke all on function private.assignment_marking_kick() from public, anon, authenticated;

select cron.schedule('assignment-marking', '* * * * *', 'select private.assignment_marking_kick()');

-- 8. Self-checks --------------------------------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'submitted_assignments_queue_ai_mark' and not tgisinternal) then
    raise exception 'queue trigger missing';
  end if;
  if has_function_privilege('authenticated', 'public.assignment_ai_claim(integer,uuid,uuid)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_ai_record(uuid,jsonb,text,integer,text,text,integer,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_ai_request_preview(uuid,uuid)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_ai_is_admin(uuid)', 'execute')
     or has_function_privilege('anon', 'public.admin_assignment_ai_marks(text,uuid)', 'execute')
     or has_function_privilege('anon', 'public.admin_set_assignment_marks_release(text,boolean,text)', 'execute')
     or has_function_privilege('anon', 'public.admin_requeue_ai_mark(uuid,text)', 'execute')
     or has_function_privilege('anon', 'public.my_assignments()', 'execute') then
    raise exception 'grants too wide';
  end if;
  if not (pg_get_functiondef('public.my_assignments()'::regprocedure) like '%m.rationale, ''flags''%') then
    raise exception 'my_assignments: admin preview missing';
  end if;
  if pg_get_functiondef('public.my_assignments()'::regprocedure) like '%assignment_rubric_levels%'
     or pg_get_functiondef('public.my_assignments()'::regprocedure) like '%evaluation_note%' then
    raise exception 'my_assignments must not send the marking scheme';
  end if;
  if (select count(*) from cron.job where jobname = 'assignment-marking') <> 1 then
    raise exception 'scheduler job missing';
  end if;
end $$;

commit;
