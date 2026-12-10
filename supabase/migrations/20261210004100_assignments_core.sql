-- =============================================================================
-- 20261210004100 — Assignments (Modules 1–11): set-up, PDF uploads, one-time submission, deadlines,
--                  extensions and reopening
-- =============================================================================
-- Run AFTER 20261209004000. Single transaction; re-runnable.
--
-- WHY (requested 9–10 Dec 2026): one written assignment at the end of every module. A student uploads a PDF; the
-- Edge Function "assignment-check" reads it and lists what may cost marks; the student then submits ONCE. Only an
-- unreadable file or one without typed text (images only) is refused. Marking comes in a later migration.
--
-- WHAT IT ADDS
--   Tables, all in the PRIVATE schema (never exposed through the API; reached only through the functions below):
--     private.assignments                one per module: title, task, instructions, template, file rules, marks, status
--     private.assignment_checks          what the server checks in an upload (warnings for the student and the marker)
--     private.assignment_rubric_levels   the marking scheme (students see it)
--     private.assignment_samples         weak / medium / strong sample answers — ADMINS ONLY, never shown to students
--     private.assignment_marking_guides  "what to look for" per mark and notes for markers — ADMINS ONLY
--     private.assignment_extensions      a later deadline for one student (set by an admin)
--     private.assignment_uploads         every uploaded file and what the server found in it
--     private.submitted_assignments      the submission: one active per student per assignment
--   Storage bucket "assignment-files" (PRIVATE, PDF only, ≤ 10 MB): <student id>/<assignment id>/upload-NN.pdf with
--     NN = 01–30. A student can only ADD files to their own folder while the assignment is open for them (no replace,
--     no delete) and read their own files. Admins can read every file.
--   Functions
--     students       public.my_assignments(), public.submit_assignment(upload id)
--     storage rule   public.assignment_upload_allowed(object name)
--     Edge Function  public.assignment_check_context(...), public.assignment_record_upload(...)   (service_role only)
--     admins         public.admin_assignments(), public.admin_assignment_students(id),
--                    public.admin_assignment_submission(id, student), public.admin_extend_assignment(id, student, date, reason),
--                    public.admin_reopen_assignment(id, student, reason), public.admin_assignment_marking_guide(id)
--
-- THE RULES
--   Deadline: the end (11:59 PM IST) of the module's "assignment due" date in the programme calendar (cohort_events
--     kind 'assignment_due'; admins edit it on the Calendar page), unless the assignment has its own due_at. An
--     extension moves it later for one student. After the deadline nothing can be uploaded or submitted.
--   One submission: a unique index allows one active submission per student per assignment, and only
--     public.submit_assignment creates it — for an upload the server read successfully. An admin's reopen keeps the
--     submission and its file (marked reopened) and lets the student submit once more before their deadline.
--   Who: registered students for whom the module is open (private.module_open_for: release, per-student access,
--     suspension). Admins (student view) can open, upload and check, without a deadline, but never submit.
--
-- NOT CHANGED: public.assignment_submissions (the unused Nov 14 table; retired later), lessons, quizzes, the Online
--   lock, every existing row and policy.
--
-- ROLLBACK: supabase/rollback/20261210004100_assignments_core.down.sql
-- VERIFY:   supabase/tests/20261210004100_assignments_core_readonly_verification.sql
-- TESTS:    supabase/tests/assignment_submission_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.module_open_for(uuid,smallint)') is null
     or to_regprocedure('private.require_student(uuid)') is null
     or to_regprocedure('private.audit(uuid,text,uuid,jsonb)') is null
     or to_regprocedure('private.is_registered(uuid)') is null then
    raise exception '20261124001000 (admin access) and 20261207003300 (per-student access) must be applied first';
  end if;
end $$;

-- -----------------------------------------------------------------------------
-- 1. Assignment set-up
-- -----------------------------------------------------------------------------
create table if not exists private.assignments (
  id              text        primary key check (id ~ '^[a-z0-9][a-z0-9-]{1,40}$'),
  module_id       smallint    not null unique check (module_id between 2 and 12),
  title           text        not null check (char_length(title) between 1 and 200),
  task            text        not null check (char_length(task) between 1 and 4000),
  instructions    jsonb       not null default '[]'::jsonb check (jsonb_typeof(instructions) = 'array'),
  template        jsonb       not null default '{}'::jsonb check (jsonb_typeof(template) = 'object'),
  file_rules      jsonb       not null default '{}'::jsonb check (jsonb_typeof(file_rules) = 'object'),
  total_marks     numeric(5,2) not null check (total_marks > 0),
  evaluation_note text        check (evaluation_note is null or char_length(evaluation_note) <= 4000),
  due_at          timestamptz,
  status          text        not null default 'draft' check (status in ('draft', 'published')),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
comment on table private.assignments is
  'One written assignment per module (module_id 2–12 = Modules 1–11). due_at NULL = end of the calendar''s assignment-due day (IST). Students see it through public.my_assignments() once published and the module is open for them.';
alter table private.assignments enable row level security;
revoke all on table private.assignments from public, anon, authenticated;

create table if not exists private.assignment_checks (
  assignment_id text     not null references private.assignments (id) on delete cascade,
  id            text     not null check (id ~ '^[a-z0-9_]{1,40}$'),
  position      smallint not null,
  kind          text     not null check (kind in ('field_filled', 'table_headings', 'table_rows_min', 'table_columns_filled',
                                                    'columns_differ', 'references_min', 'forbidden_source',
                                                    'images_ignored', 'file_name')),
  title         text     not null check (char_length(title) between 1 and 200),
  settings      jsonb    not null default '{}'::jsonb check (jsonb_typeof(settings) = 'object'),
  message       text     check (message is null or char_length(message) <= 600),
  primary key (assignment_id, id)
);
comment on table private.assignment_checks is
  'What the server looks for in an upload. None of them blocks a submission: a requirement that is not met is a warning for the student and a note for the marker (it can reduce marks).';
alter table private.assignment_checks enable row level security;
revoke all on table private.assignment_checks from public, anon, authenticated;

create table if not exists private.assignment_rubric_levels (
  assignment_id text         not null references private.assignments (id) on delete cascade,
  criterion     text         not null default 'Assignment submission' check (char_length(criterion) between 1 and 200),
  marks         numeric(5,2) not null check (marks >= 0),
  description   text         not null check (char_length(description) between 1 and 2000),
  position      smallint     not null,
  primary key (assignment_id, criterion, marks)
);
comment on table private.assignment_rubric_levels is 'The marking scheme of each assignment (students see it).';
alter table private.assignment_rubric_levels enable row level security;
revoke all on table private.assignment_rubric_levels from public, anon, authenticated;

create table if not exists private.assignment_samples (
  assignment_id  text         not null references private.assignments (id) on delete cascade,
  level          text         not null check (level in ('weak', 'medium', 'strong')),
  answer         jsonb        not null check (jsonb_typeof(answer) = 'object'),
  expected_min   numeric(5,2) not null,
  expected_max   numeric(5,2) not null,
  quality_note   text         check (quality_note is null or char_length(quality_note) <= 2000),
  alignment_note text         check (alignment_note is null or char_length(alignment_note) <= 2000),
  updated_at     timestamptz  not null default now(),
  updated_by     uuid,
  primary key (assignment_id, level),
  check (expected_min >= 0 and expected_min <= expected_max)
);
comment on table private.assignment_samples is
  'ADMINS ONLY. The three sample answers (weak, medium, strong) of each assignment with the marks they illustrate. Never shown to students; reached only through public.admin_assignment_marking_guide().';
alter table private.assignment_samples enable row level security;
revoke all on table private.assignment_samples from public, anon, authenticated;

create table if not exists private.assignment_marking_guides (
  assignment_id  text        primary key references private.assignments (id) on delete cascade,
  how_to_read    text        check (how_to_read is null or char_length(how_to_read) <= 2000),
  level_guidance jsonb       not null default '[]'::jsonb check (jsonb_typeof(level_guidance) = 'array'),
  notes          jsonb       not null default '[]'::jsonb check (jsonb_typeof(notes) = 'array'),
  updated_at     timestamptz not null default now(),
  updated_by     uuid
);
comment on table private.assignment_marking_guides is
  'ADMINS ONLY. What to look for at each mark and notes for markers. Never shown to students.';
alter table private.assignment_marking_guides enable row level security;
revoke all on table private.assignment_marking_guides from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Extensions, uploads, submissions
-- -----------------------------------------------------------------------------
create table if not exists private.assignment_extensions (
  assignment_id text        not null references private.assignments (id) on delete cascade,
  user_id       uuid        not null references auth.users (id) on delete cascade,
  due_at        timestamptz not null,
  reason        text        check (reason is null or char_length(reason) <= 300),
  granted_by    uuid,
  granted_at    timestamptz not null default now(),
  primary key (assignment_id, user_id)
);
comment on table private.assignment_extensions is
  'A later deadline for one student (exclusive end instant). Written only through public.admin_extend_assignment.';
alter table private.assignment_extensions enable row level security;
revoke all on table private.assignment_extensions from public, anon, authenticated;

create table if not exists private.assignment_uploads (
  id            uuid        primary key default gen_random_uuid(),
  assignment_id text        not null references private.assignments (id) on delete cascade,
  user_id       uuid        not null references auth.users (id) on delete cascade,
  storage_path  text        not null unique,
  file_name     text        not null check (char_length(file_name) between 1 and 255),
  size_bytes    bigint      not null check (size_bytes >= 0),
  sha256        text        check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
  product_type  text        check (product_type in ('existing', 'own_idea')),
  pages         integer     check (pages is null or pages >= 0),
  words         integer     check (words is null or words >= 0),
  extracted     jsonb,
  checks        jsonb       not null default '[]'::jsonb check (jsonb_typeof(checks) = 'array'),
  blocking_ok   boolean     not null,
  checked_at    timestamptz not null default now()
);
comment on table private.assignment_uploads is
  'Every uploaded file the Edge Function read: the student''s own file name, size, fingerprint, the text and table it found, and the check results. blocking_ok = false: unreadable / no typed text, cannot be submitted. Written only by public.assignment_record_upload (service_role).';
create index if not exists assignment_uploads_owner_idx on private.assignment_uploads (assignment_id, user_id, checked_at desc);
alter table private.assignment_uploads enable row level security;
revoke all on table private.assignment_uploads from public, anon, authenticated;

create table if not exists private.submitted_assignments (
  id            uuid        primary key default gen_random_uuid(),
  assignment_id text        not null references private.assignments (id) on delete restrict,
  user_id       uuid        not null references auth.users (id) on delete cascade,
  upload_id     uuid        not null unique references private.assignment_uploads (id) on delete cascade,
  submitted_at  timestamptz not null default now(),
  due_at        timestamptz,
  status        text        not null default 'submitted'
                            check (status in ('submitted', 'pending_review', 'awaiting_marks', 'marked', 'published')),
  reopened_at   timestamptz,
  reopened_by   uuid,
  reopen_reason text        check (reopen_reason is null or char_length(reopen_reason) <= 300),
  published_at  timestamptz
);
comment on table private.submitted_assignments is
  'Submissions. At most ONE active (reopened_at IS NULL) per student per assignment — enforced by a unique index. Created only through public.submit_assignment; an admin reopen keeps the row and its file. due_at = the student''s deadline when they submitted.';
create unique index if not exists submitted_assignments_one_active
  on private.submitted_assignments (assignment_id, user_id) where reopened_at is null;
create index if not exists submitted_assignments_assignment_idx on private.submitted_assignments (assignment_id, submitted_at);
alter table private.submitted_assignments enable row level security;
revoke all on table private.submitted_assignments from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Rules: deadline and state
-- -----------------------------------------------------------------------------
-- The deadline as an exclusive instant: midnight IST after the calendar's due date (= submissions until 11:59 PM IST).
create or replace function private.assignment_base_due(p_assignment text)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(a.due_at,
                  (select (((e.start_at at time zone 'Asia/Kolkata')::date + 1)::timestamp at time zone 'Asia/Kolkata')
                     from public.cohort_events e
                    where e.kind = 'assignment_due' and e.module_number = a.module_id - 1
                    order by e.start_at desc
                    limit 1))
    from private.assignments a
   where a.id = p_assignment;
$$;
revoke all on function private.assignment_base_due(text) from public, anon, authenticated;

-- The student's own deadline: the later of the assignment's deadline and their extension. NULL = no deadline set.
create or replace function private.assignment_due_for(p_user uuid, p_assignment text)
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select greatest(private.assignment_base_due(p_assignment),
                  (select x.due_at from private.assignment_extensions x where x.assignment_id = p_assignment and x.user_id = p_user));
$$;
revoke all on function private.assignment_due_for(uuid, text) from public, anon, authenticated;

-- not_found (no such assignment / draft for a student) | locked (not registered, module not open, suspended)
-- | submitted (an active submission exists) | closed (deadline passed) | open
create or replace function private.assignment_state_for(p_user uuid, p_assignment text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_module smallint;
  v_status text;
  v_due    timestamptz;
begin
  if p_user is null or p_assignment is null then
    return 'not_found';
  end if;
  select a.module_id, a.status into v_module, v_status from private.assignments a where a.id = p_assignment;
  if not found then
    return 'not_found';
  end if;
  if v_status <> 'published' and not private.is_admin(p_user) then
    return 'not_found';
  end if;
  if not private.is_registered(p_user) or not private.module_open_for(p_user, v_module) then
    return 'locked';
  end if;
  if exists (select 1 from private.submitted_assignments s
              where s.assignment_id = p_assignment and s.user_id = p_user and s.reopened_at is null) then
    return 'submitted';
  end if;
  if private.is_admin(p_user) then
    return 'open';   -- admins (student view): no deadline; they can never submit
  end if;
  v_due := private.assignment_due_for(p_user, p_assignment);
  if v_due is not null and now() >= v_due then
    return 'closed';
  end if;
  return 'open';
end;
$$;
revoke all on function private.assignment_state_for(uuid, text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Storage: private bucket, own-folder rules
-- -----------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('assignment-files', 'assignment-files', false, 10485760, array['application/pdf'])
on conflict (id) do update
  set public             = false,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- May the caller add this object? Only <own id>/<assignment>/upload-01..30.pdf while the assignment is open for them.
create or replace function public.assignment_upload_allowed(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m     text[];
begin
  if v_uid is null or p_name is null then
    return false;
  end if;
  m := regexp_match(p_name, '^([0-9a-f-]{36})/([a-z0-9][a-z0-9-]{1,40})/upload-([0-9]{2})\.pdf$');
  if m is null or m[1] <> v_uid::text or m[3]::int not between 1 and 30 then
    return false;
  end if;
  return private.assignment_state_for(v_uid, m[2]) = 'open';
end;
$$;
comment on function public.assignment_upload_allowed(text) is
  'Storage rule for bucket assignment-files: the caller may add <own id>/<assignment id>/upload-NN.pdf (NN 01–30) only while that assignment is open for them.';
revoke all on function public.assignment_upload_allowed(text) from public, anon, authenticated;
grant execute on function public.assignment_upload_allowed(text) to authenticated;

drop policy if exists "Students add their own assignment files" on storage.objects;
create policy "Students add their own assignment files"
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'assignment-files' and public.assignment_upload_allowed(name));

drop policy if exists "Students read their own assignment files" on storage.objects;
create policy "Students read their own assignment files"
  on storage.objects
  for select
  to authenticated
  using (bucket_id = 'assignment-files' and (storage.foldername(name))[1] = (select auth.uid())::text);

drop policy if exists "Admins read assignment files" on storage.objects;
create policy "Admins read assignment files"
  on storage.objects
  for select
  to authenticated
  using (bucket_id = 'assignment-files' and (select public.am_i_admin()));
-- No update or delete policy: nobody can replace or remove an assignment file through the API.

-- -----------------------------------------------------------------------------
-- 5. Edge Function "assignment-check" (service_role only)
-- -----------------------------------------------------------------------------
create or replace function public.assignment_check_context(p_user uuid, p_assignment text, p_path text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_state text;
  a       private.assignments%rowtype;
begin
  if p_user is null or p_assignment is null or p_assignment !~ '^[a-z0-9][a-z0-9-]{1,40}$'
     or p_path is null or p_path !~ ('^' || p_user::text || '/' || p_assignment || '/upload-[0-9]{2}\.pdf$') then
    return jsonb_build_object('ok', false, 'reason', 'bad_path');
  end if;
  v_state := private.assignment_state_for(p_user, p_assignment);
  if v_state <> 'open' then
    return jsonb_build_object('ok', false, 'reason', v_state);
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'assignment-files' and o.name = p_path) then
    return jsonb_build_object('ok', false, 'reason', 'file_missing');
  end if;
  select * into a from private.assignments where id = p_assignment;
  return jsonb_build_object(
    'ok', true,
    'is_admin', private.is_admin(p_user),
    'template', a.template,
    'file_rules', a.file_rules,
    'checks', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title,
                                                            'settings', c.settings, 'message', c.message) order by c.position)
                          from private.assignment_checks c where c.assignment_id = p_assignment), '[]'::jsonb));
end;
$$;
comment on function public.assignment_check_context(uuid, text, text) is
  'service_role (Edge Function assignment-check): may this student''s uploaded file be checked now, and the assignment''s template and checks.';
revoke all on function public.assignment_check_context(uuid, text, text) from public, anon, authenticated;
grant execute on function public.assignment_check_context(uuid, text, text) to service_role;

create or replace function public.assignment_record_upload(
  p_user uuid, p_assignment text, p_path text, p_file_name text, p_size bigint, p_sha256 text, p_product_type text,
  p_pages integer, p_words integer, p_extracted jsonb, p_checks jsonb, p_blocking_ok boolean)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ctx  jsonb;
  v_id   uuid;
  v_name text := left(nullif(btrim(regexp_replace(coalesce(p_file_name, ''), '[[:cntrl:]]', '', 'g')), ''), 255);
begin
  v_ctx := public.assignment_check_context(p_user, p_assignment, p_path);
  if not coalesce((v_ctx ->> 'ok')::boolean, false) then
    raise exception 'upload_not_allowed: %', v_ctx ->> 'reason' using errcode = '42501';
  end if;
  if p_checks is null or jsonb_typeof(p_checks) <> 'array' or p_blocking_ok is null then
    raise exception 'invalid_request: checks and blocking_ok are required' using errcode = '22023';
  end if;
  if p_extracted is not null and octet_length(p_extracted::text) > 1000000 then
    raise exception 'invalid_request: extracted text is too large' using errcode = '22023';
  end if;
  insert into private.assignment_uploads as u
    (assignment_id, user_id, storage_path, file_name, size_bytes, sha256, product_type, pages, words, extracted, checks, blocking_ok)
  values (p_assignment, p_user, p_path, coalesce(v_name, 'answer.pdf'), greatest(coalesce(p_size, 0), 0), lower(p_sha256),
          case when p_product_type in ('existing', 'own_idea') then p_product_type end,
          p_pages, p_words, p_extracted, p_checks, p_blocking_ok)
  on conflict (storage_path) do update
    set file_name = excluded.file_name, size_bytes = excluded.size_bytes, sha256 = excluded.sha256,
        product_type = excluded.product_type, pages = excluded.pages, words = excluded.words,
        extracted = excluded.extracted, checks = excluded.checks, blocking_ok = excluded.blocking_ok, checked_at = now()
    where u.user_id = excluded.user_id
  returning u.id into v_id;
  if v_id is null then
    raise exception 'upload_not_allowed: not your file' using errcode = '42501';
  end if;
  return v_id;
end;
$$;
comment on function public.assignment_record_upload(uuid, text, text, text, bigint, text, text, integer, integer, jsonb, jsonb, boolean) is
  'service_role (Edge Function assignment-check): saves what the server found in one uploaded file. Re-checks the same rules as assignment_check_context.';
revoke all on function public.assignment_record_upload(uuid, text, text, text, bigint, text, text, integer, integer, jsonb, jsonb, boolean)
  from public, anon, authenticated;
grant execute on function public.assignment_record_upload(uuid, text, text, text, bigint, text, text, integer, integer, jsonb, jsonb, boolean)
  to service_role;

-- -----------------------------------------------------------------------------
-- 6. Students
-- -----------------------------------------------------------------------------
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
                   'total_marks', a.total_marks, 'evaluation_note', a.evaluation_note,
                   'rubric', (select coalesce(jsonb_agg(jsonb_build_object('criterion', r.criterion, 'marks', r.marks,
                                                                           'description', r.description) order by r.position), '[]'::jsonb)
                                from private.assignment_rubric_levels r where r.assignment_id = a.id),
                   'state', st.state,
                   'draft', a.status = 'draft',
                   'is_admin', private.is_admin(v_uid),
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
                                                               'pages', u.pages, 'words', u.words)
                                       from private.assignment_uploads u
                                      where u.assignment_id = a.id and u.user_id = v_uid
                                        and not exists (select 1 from private.submitted_assignments s where s.upload_id = u.id)
                                        and u.checked_at > coalesce((select max(s.reopened_at) from private.submitted_assignments s
                                                                      where s.assignment_id = a.id and s.user_id = v_uid), '-infinity'::timestamptz)
                                      order by u.checked_at desc
                                      limit 1),
                   'next_upload', (select coalesce(max((substring(o.name from 'upload-([0-9]{2})\.pdf$'))::int), 0) + 1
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
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Never includes sample answers or marker notes.';
revoke all on function public.my_assignments() from public, anon, authenticated;
grant execute on function public.my_assignments() to authenticated;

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
    raise exception 'file_not_accepted: this file could not be read as a typed PDF' using errcode = '22023';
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
comment on function public.submit_assignment(uuid) is
  'The one-time submission: the caller''s own checked, readable upload, while the assignment is open for them (before their deadline, not yet submitted). Admins cannot submit.';
revoke all on function public.submit_assignment(uuid) from public, anon, authenticated;
grant execute on function public.submit_assignment(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 7. Admins
-- -----------------------------------------------------------------------------
create or replace function public.admin_assignments()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'status', a.status,
             'total_marks', a.total_marks, 'due_at', private.assignment_base_due(a.id),
             'module_released', (select r.released from public.curriculum_module_releases r where r.module_id = a.module_id),
             'students', (select count(*) from public.student_registrations r where not private.is_admin(r.user_id)),
             'submitted', (select count(*) from private.submitted_assignments s
                            where s.assignment_id = a.id and s.reopened_at is null and not private.is_admin(s.user_id)),
             'extensions', (select count(*) from private.assignment_extensions e where e.assignment_id = a.id),
             'reopened', (select count(*) from private.submitted_assignments s where s.assignment_id = a.id and s.reopened_at is not null),
             'samples', (select count(*) from private.assignment_samples x where x.assignment_id = a.id))
           order by a.module_id)
      from private.assignments a), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_assignments() from public, anon, authenticated;
grant execute on function public.admin_assignments() to authenticated;

create or replace function public.admin_assignment_students(p_assignment text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'user_id', r.user_id, 'full_name', p.full_name, 'email', p.email, 'student_code', r.student_code,
             'state', private.assignment_state_for(r.user_id, p_assignment),
             'due_at', private.assignment_due_for(r.user_id, p_assignment),
             'extension', (select jsonb_build_object('due_at', e.due_at, 'reason', e.reason, 'granted_at', e.granted_at)
                             from private.assignment_extensions e where e.assignment_id = p_assignment and e.user_id = r.user_id),
             'submitted_at', s.submitted_at, 'status', s.status, 'file_name', u.file_name, 'upload_id', u.id,
             'warnings', (select count(*) from jsonb_array_elements(coalesce(u.checks, '[]'::jsonb)) c where c ->> 'status' = 'warn'),
             'uploads', (select count(*) from private.assignment_uploads x where x.assignment_id = p_assignment and x.user_id = r.user_id),
             'reopens', (select count(*) from private.submitted_assignments z
                          where z.assignment_id = p_assignment and z.user_id = r.user_id and z.reopened_at is not null))
           order by lower(coalesce(p.full_name, p.email)))
      from public.student_registrations r
      join public.profiles p on p.id = r.user_id
      left join private.submitted_assignments s
             on s.assignment_id = p_assignment and s.user_id = r.user_id and s.reopened_at is null
      left join private.assignment_uploads u on u.id = s.upload_id
     where not private.is_admin(r.user_id)), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_assignment_students(text) from public, anon, authenticated;
grant execute on function public.admin_assignment_students(text) to authenticated;

create or replace function public.admin_assignment_submission(p_assignment text, p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  perform private.require_student(p_user);
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return (
    select jsonb_build_object(
      'student', (select jsonb_build_object('user_id', p.id, 'full_name', p.full_name, 'email', p.email,
                                            'student_code', (select r.student_code from public.student_registrations r where r.user_id = p.id))
                    from public.profiles p where p.id = p_user),
      'assignment', jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'total_marks', a.total_marks,
                                       'template', a.template),
      'state', private.assignment_state_for(p_user, a.id),
      'base_due_at', private.assignment_base_due(a.id),
      'due_at', private.assignment_due_for(p_user, a.id),
      'extension', (select jsonb_build_object('due_at', e.due_at, 'reason', e.reason, 'granted_at', e.granted_at,
                                              'granted_by_email', (select au.email from auth.users au where au.id = e.granted_by))
                      from private.assignment_extensions e where e.assignment_id = a.id and e.user_id = p_user),
      'submission', (select jsonb_build_object('id', s.id, 'submitted_at', s.submitted_at, 'status', s.status, 'due_at', s.due_at,
                                               'upload', to_jsonb(u) - 'user_id')
                       from private.submitted_assignments s
                       join private.assignment_uploads u on u.id = s.upload_id
                      where s.assignment_id = a.id and s.user_id = p_user and s.reopened_at is null),
      'history', (select coalesce(jsonb_agg(jsonb_build_object(
                          'submitted_at', s.submitted_at, 'reopened_at', s.reopened_at, 'reopen_reason', s.reopen_reason,
                          'reopened_by_email', (select au.email from auth.users au where au.id = s.reopened_by),
                          'file_name', u.file_name, 'storage_path', u.storage_path, 'upload_id', u.id) order by s.submitted_at), '[]'::jsonb)
                    from private.submitted_assignments s
                    join private.assignment_uploads u on u.id = s.upload_id
                   where s.assignment_id = a.id and s.user_id = p_user and s.reopened_at is not null),
      'uploads', (select coalesce(jsonb_agg(jsonb_build_object(
                          'upload_id', u.id, 'file_name', u.file_name, 'storage_path', u.storage_path, 'checked_at', u.checked_at,
                          'blocking_ok', u.blocking_ok, 'size_bytes', u.size_bytes, 'pages', u.pages, 'words', u.words,
                          'warnings', (select count(*) from jsonb_array_elements(u.checks) c where c ->> 'status' = 'warn'),
                          'submitted', exists (select 1 from private.submitted_assignments s where s.upload_id = u.id))
                          order by u.checked_at desc), '[]'::jsonb)
                    from private.assignment_uploads u where u.assignment_id = a.id and u.user_id = p_user))
      from private.assignments a
     where a.id = p_assignment);
end;
$$;
revoke all on function public.admin_assignment_submission(text, uuid) from public, anon, authenticated;
grant execute on function public.admin_assignment_submission(text, uuid) to authenticated;

-- A later deadline for one student: until 11:59 PM IST on p_due_date. p_due_date NULL removes the extension.
create or replace function public.admin_extend_assignment(p_assignment text, p_user uuid, p_due_date date, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin  uuid := private.require_admin();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_title  text;
  v_before timestamptz;
  v_due    timestamptz;
begin
  perform private.require_student(p_user);
  select a.title into v_title from private.assignments a where a.id = p_assignment;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  if v_reason is not null and char_length(v_reason) > 300 then
    raise exception 'invalid_request: the reason is too long' using errcode = '22023';
  end if;
  select x.due_at into v_before from private.assignment_extensions x where x.assignment_id = p_assignment and x.user_id = p_user;

  if p_due_date is null then
    delete from private.assignment_extensions x where x.assignment_id = p_assignment and x.user_id = p_user;
  else
    v_due := ((p_due_date + 1)::timestamp at time zone 'Asia/Kolkata');
    if v_due <= now() then
      raise exception 'invalid_date: choose today or a later date' using errcode = '22023';
    end if;
    insert into private.assignment_extensions (assignment_id, user_id, due_at, reason, granted_by, granted_at)
    values (p_assignment, p_user, v_due, v_reason, v_admin, now())
    on conflict (assignment_id, user_id) do update
      set due_at = excluded.due_at, reason = excluded.reason, granted_by = excluded.granted_by, granted_at = excluded.granted_at;
  end if;

  perform private.audit(v_admin, 'assignment_extension', p_user, jsonb_build_object(
    'assignment_id', p_assignment, 'title', v_title, 'before', v_before, 'after', v_due, 'reason', v_reason));
  return jsonb_build_object('due_at', private.assignment_due_for(p_user, p_assignment), 'extension_due_at', v_due);
end;
$$;
revoke all on function public.admin_extend_assignment(text, uuid, date, text) from public, anon, authenticated;
grant execute on function public.admin_extend_assignment(text, uuid, date, text) to authenticated;

-- Reopen: the active submission is kept (marked reopened, file kept) and the student may submit once more.
create or replace function public.admin_reopen_assignment(p_assignment text, p_user uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin  uuid := private.require_admin();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_title  text;
  s        private.submitted_assignments%rowtype;
  v_file   text;
  v_due    timestamptz;
begin
  perform private.require_student(p_user);
  select a.title into v_title from private.assignments a where a.id = p_assignment;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  if v_reason is not null and char_length(v_reason) > 300 then
    raise exception 'invalid_request: the reason is too long' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user::text || ':assignment:' || p_assignment, 0));
  select * into s from private.submitted_assignments x
   where x.assignment_id = p_assignment and x.user_id = p_user and x.reopened_at is null
   for update;
  if not found then
    raise exception 'not_submitted: this student has not submitted this assignment' using errcode = '22023';
  end if;
  if s.status in ('marked', 'published') then
    raise exception 'already_marked: a marked submission cannot be reopened' using errcode = '22023';
  end if;
  v_due := private.assignment_due_for(p_user, p_assignment);
  if v_due is not null and now() >= v_due then
    raise exception 'deadline_passed: give the student an extension first, then reopen' using errcode = '22023';
  end if;
  update private.submitted_assignments
     set reopened_at = now(), reopened_by = v_admin, reopen_reason = v_reason
   where id = s.id;
  select u.file_name into v_file from private.assignment_uploads u where u.id = s.upload_id;
  perform private.audit(v_admin, 'assignment_reopen', p_user, jsonb_build_object(
    'assignment_id', p_assignment, 'title', v_title, 'file_name', v_file, 'submitted_at', s.submitted_at, 'reason', v_reason));
  return jsonb_build_object('reopened', true, 'due_at', v_due);
end;
$$;
revoke all on function public.admin_reopen_assignment(text, uuid, text) from public, anon, authenticated;
grant execute on function public.admin_reopen_assignment(text, uuid, text) to authenticated;

create or replace function public.admin_assignment_marking_guide(p_assignment text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'columns', (select coalesce(jsonb_agg(c.v ->> 'label' order by c.i), '[]'::jsonb)
                  from private.assignments a
                  cross join lateral jsonb_array_elements(coalesce(a.template -> 'table' -> 'columns', '[]'::jsonb)) with ordinality c(v, i)
                 where a.id = p_assignment),
    'guide', (select jsonb_build_object('how_to_read', g.how_to_read, 'level_guidance', g.level_guidance, 'notes', g.notes)
                from private.assignment_marking_guides g where g.assignment_id = p_assignment),
    'samples', (select coalesce(jsonb_agg(jsonb_build_object(
                         'level', x.level, 'expected_min', x.expected_min, 'expected_max', x.expected_max,
                         'quality_note', x.quality_note, 'alignment_note', x.alignment_note, 'answer', x.answer)
                         order by array_position(array['weak', 'medium', 'strong'], x.level)), '[]'::jsonb)
                  from private.assignment_samples x where x.assignment_id = p_assignment));
end;
$$;
comment on function public.admin_assignment_marking_guide(text) is 'ADMINS ONLY: the sample answers and marking guidance of one assignment.';
revoke all on function public.admin_assignment_marking_guide(text) from public, anon, authenticated;
grant execute on function public.admin_assignment_marking_guide(text) to authenticated;

-- -----------------------------------------------------------------------------
-- 8. Self-checks
-- -----------------------------------------------------------------------------
do $$
begin
  if (select count(*) from storage.buckets where id = 'assignment-files' and public = false
        and file_size_limit = 10485760 and allowed_mime_types = array['application/pdf']) <> 1 then
    raise exception 'assignment-files bucket must exist, private, PDF only, 10 MB';
  end if;
  if (select count(*) from pg_policy where polrelid = 'storage.objects'::regclass
        and polname in ('Students add their own assignment files', 'Students read their own assignment files',
                        'Admins read assignment files')) <> 3 then
    raise exception 'assignment file policies missing';
  end if;
  if exists (select 1 from pg_policy where polrelid = 'storage.objects'::regclass
               and polname ilike '%assignment%' and polcmd in ('w', 'd', '*')) then
    raise exception 'assignment files must not be replaceable or deletable through the API';
  end if;
  if has_table_privilege('authenticated', 'private.submitted_assignments', 'select')
     or has_table_privilege('authenticated', 'private.assignment_samples', 'select')
     or has_table_privilege('anon', 'private.assignment_samples', 'select') then
    raise exception 'assignment tables must not be readable through the API';
  end if;
  if has_function_privilege('authenticated', 'public.assignment_record_upload(uuid, text, text, text, bigint, text, text, integer, integer, jsonb, jsonb, boolean)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_check_context(uuid, text, text)', 'execute') then
    raise exception 'Edge Function helpers must be service_role only';
  end if;
end $$;

commit;
