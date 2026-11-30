-- =============================================================================
-- 20261130002300 — Registration only for listed students; applications from everyone else
-- =============================================================================
-- Run AFTER 20261121000200 (registration rules), 20261124001000 (admins, audit), 20261130002200.
-- Single transaction; re-runnable.
--
-- WHAT IT DOES
--   * private.registration_allowlist — the emails allowed to register (this batch). Private: never readable
--     through the API. The batch's emails are NOT in this file (personal data): they are loaded separately by
--     the program team (SQL Editor) or added by an admin approving an application.
--   * private.registration_applications — details sent by people whose email is not on the list (the same
--     registration form, never the password), with status pending / approved / rejected.
--   * public.registration_email_allowed(email) — register page: is this email on the list? true / false /
--     NULL (not checked: busy or too many checks). Only answers for the email asked; never lists anything.
--   * public.submit_registration_application(email, details) — register page, for an email not on the list:
--     saves (or updates) the application as pending. Rate-limited. Returns 'pending', or 'allowed' when the
--     email is in fact on the list (the page then registers normally).
--   * private.apply_registration — the registration step (email sign-up AND completion after Google
--     sign-in) now refuses an email that is not on the list: 'registration_not_allowed' (42501). This is the
--     real lock; the page check only gives a friendly path.
--   * Admin: admin_list_registration_applications(), admin_get_registration_application(id),
--     admin_decide_registration_application(id, 'approve' | 'reject', note). Approve adds the email to the
--     list (the person can then register with it); reject marks the application rejected (and takes back an
--     earlier approval, unless that email has already registered). Every decision is in the audit log.
--
-- UNCHANGED: login, admins, students already registered, the Online lock, every other registration rule.
--
-- TESTS: a transaction-local switch lets the database test suites (owner, SQL) register their example
--   students: select set_config('aiw.registration_allowlist_bypass', 'on', true); — it cannot be set through
--   the API (no API role can run SQL or set settings).
--
-- ROLLBACK: supabase/rollback/20261130002300_registration_allowlist.down.sql
-- VERIFY:   supabase/tests/20261130002300_registration_allowlist_readonly_verification.sql
-- TESTS:    supabase/tests/registration_allowlist_checks.sql
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. Tables (private)
-- -----------------------------------------------------------------------------
create table if not exists private.registration_allowlist (
  email     text        primary key
                        check (email = lower(btrim(email)) and email ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' and char_length(email) <= 254),
  source    text        not null default 'initial' check (source in ('initial', 'approved', 'admin')),
  note      text        check (note is null or char_length(note) <= 300),
  added_at  timestamptz not null default now(),
  added_by  uuid
);
comment on table private.registration_allowlist is
  'Emails allowed to register (this batch). initial = loaded by the program team; approved = an admin approved the application.';
alter table private.registration_allowlist enable row level security;
revoke all on table private.registration_allowlist from public, anon, authenticated;

create table if not exists private.registration_applications (
  id             bigint      generated always as identity primary key,
  email          text        not null unique
                             check (email = lower(btrim(email)) and email ~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' and char_length(email) <= 254),
  full_name      text        not null check (char_length(btrim(full_name)) between 1 and 200),
  mobile         text,
  details        jsonb       not null,
  user_id        uuid        references auth.users (id) on delete set null,
  status         text        not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  submissions    integer     not null default 1,
  submitted_at   timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  decided_at     timestamptz,
  decided_by     uuid,
  decision_note  text        check (decision_note is null or char_length(decision_note) <= 500)
);
comment on table private.registration_applications is
  'Registration details sent by people whose email is not on private.registration_allowlist (never the password). Admins approve or reject.';
create index if not exists registration_applications_status_idx on private.registration_applications (status, updated_at desc);
alter table private.registration_applications enable row level security;
revoke all on table private.registration_applications from public, anon, authenticated;

create table if not exists private.registration_check_log (
  checked_at timestamptz not null default now()
);
create index if not exists registration_check_log_at_idx on private.registration_check_log (checked_at);
alter table private.registration_check_log enable row level security;
revoke all on table private.registration_check_log from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. The rule
-- -----------------------------------------------------------------------------
create or replace function private.registration_allowed(p_email text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(current_setting('aiw.registration_allowlist_bypass', true), '') = 'on'
      or exists (select 1 from private.registration_allowlist a where a.email = lower(btrim(coalesce(p_email, ''))));
$$;
comment on function private.registration_allowed(text) is
  'True when the email is on private.registration_allowlist (or the owner-only test switch aiw.registration_allowlist_bypass is on in this transaction).';
revoke all on function private.registration_allowed(text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 3. Register page: is this email allowed?
-- -----------------------------------------------------------------------------
create or replace function public.registration_email_allowed(p_email text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
set lock_timeout = '1500ms'
as $$
declare
  v_email text := lower(btrim(coalesce(left(p_email, 1000), '')));
begin
  if char_length(v_email) not between 3 and 254 or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
    return false;
  end if;
  begin
    perform pg_advisory_xact_lock(hashtext('aiw_registration_check'));
  exception when lock_not_available then
    return null;                                   -- busy: not checked
  end;
  delete from private.registration_check_log where checked_at < now() - interval '1 day';
  -- One limit for everyone (students of one batch often share a network, so no per-network limit).
  if (select count(*) from private.registration_check_log where checked_at > now() - interval '1 hour') >= 1000 then
    return null;
  end if;
  insert into private.registration_check_log default values;
  return exists (select 1 from private.registration_allowlist a where a.email = v_email);
end;
$$;
comment on function public.registration_email_allowed(text) is
  'Register page: true if this email may register, false if not, NULL when not checked (busy / limit). Returns only a boolean.';
revoke all on function public.registration_email_allowed(text) from public, anon, authenticated;
grant execute on function public.registration_email_allowed(text) to anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Register page: application from an email that is not on the list
-- -----------------------------------------------------------------------------
create or replace function public.submit_registration_application(p_email text, p_registration jsonb)
returns text
language plpgsql
volatile
security definer
set search_path = ''
set lock_timeout = '3s'
as $$
declare
  v_email text := lower(btrim(coalesce(left(p_email, 1000), '')));
  n       jsonb;
  v_uid   uuid := (select auth.uid());
  v_row   private.registration_applications%rowtype;
begin
  if char_length(v_email) not between 3 and 254 or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
    raise exception 'invalid_registration:email' using errcode = '22023';
  end if;
  n := private.normalize_registration(p_registration);       -- same rules as a registration; raises if invalid

  -- On the list after all: no application, the page registers normally.
  if exists (select 1 from private.registration_allowlist a where a.email = v_email) then
    return 'allowed';
  end if;

  perform pg_advisory_xact_lock(hashtext('aiw_registration_application'));
  -- Limit for everyone: 300 applications created or updated per hour.
  if (select count(*) from private.registration_applications where updated_at > now() - interval '1 hour') >= 300 then
    raise exception 'rate_limited: too many applications right now; please try again later' using errcode = '54000';
  end if;

  select * into v_row from private.registration_applications where email = v_email for update;
  if found then
    if v_row.updated_at > now() - interval '30 seconds' then
      return 'pending';                            -- sent again within seconds (e.g. a double click): already saved
    end if;
    update private.registration_applications a
       set full_name = n ->> 'full_name', mobile = n ->> 'mobile', details = n,
           user_id = coalesce(case when v_uid is not null and lower((select u.email from auth.users u where u.id = v_uid)) = v_email then v_uid end, a.user_id),
           status = case when a.status = 'approved' then 'approved' else 'pending' end,
           submissions = a.submissions + 1, updated_at = now(),
           decided_at = case when a.status = 'rejected' then null else a.decided_at end,
           decided_by = case when a.status = 'rejected' then null else a.decided_by end,
           decision_note = case when a.status = 'rejected' then null else a.decision_note end
     where a.id = v_row.id;
  else
    insert into private.registration_applications (email, full_name, mobile, details, user_id)
    values (v_email, n ->> 'full_name', n ->> 'mobile', n,
            case when v_uid is not null and lower((select u.email from auth.users u where u.id = v_uid)) = v_email then v_uid end);
  end if;
  return 'pending';
end;
$$;
comment on function public.submit_registration_application(text, jsonb) is
  'Register page: saves the registration details of an email that is not on the allowed list as a pending application (never a password). Returns pending, or allowed when the email is on the list.';
revoke all on function public.submit_registration_application(text, jsonb) from public, anon, authenticated;
grant execute on function public.submit_registration_application(text, jsonb) to anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. The real lock: the registration step refuses emails that are not on the list
-- -----------------------------------------------------------------------------
create or replace function private.apply_registration(p_user_id uuid, p_reg jsonb, p_source text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  n jsonb := private.normalize_registration(p_reg); -- raises if invalid
begin
  -- 20261130002300: only emails on the batch's allowed list can register (both routes: email sign-up and
  -- completion after Google sign-in). Checked before anything is saved.
  if not private.registration_allowed((select u.email from auth.users u where u.id = p_user_id)) then
    raise exception 'registration_not_allowed: this email is not on the list of students for this batch' using errcode = '42501';
  end if;
  if p_source not in ('email_signup', 'completion') then
    raise exception 'invalid_registration:source' using errcode = '22023';
  end if;

  perform private.create_profile_for_user(p_user_id); -- make sure the profile exists

  insert into public.student_registrations (
    user_id, date_of_birth, city, college, degree, degree_other, branch,
    year_of_study, graduation_year, aspiration, preferred_slot, main_device,
    agreed_to_code_of_conduct, schedule_updates_opt_in, registration_source,
    mobile_number, learning_mode, college_id_number)
  values (
    p_user_id, (n ->> 'date_of_birth')::date, n ->> 'city', n ->> 'college', n ->> 'degree',
    n ->> 'degree_other', n ->> 'branch', n ->> 'year_of_study', (n ->> 'graduation_year')::smallint,
    n ->> 'aspiration', n ->> 'preferred_slot', n ->> 'main_device',
    true, (n ->> 'schedule_updates_opt_in')::boolean, p_source,
    n ->> 'mobile', n ->> 'learning_mode', n ->> 'college_id_number')
  on conflict (user_id) do nothing;

  if not found then
    return 'already_registered'; -- existing registration left exactly as it was
  end if;

  -- Only fill profile fields that are still empty; existing values are kept.
  update public.profiles
     set full_name     = coalesce(nullif(btrim(full_name), ''), n ->> 'full_name'),
         phone         = coalesce(nullif(btrim(phone), ''), n ->> 'mobile'),
         learning_mode = coalesce(learning_mode, n ->> 'learning_mode')
   where id = p_user_id;

  return 'saved';
end;
$$;


revoke all on function private.apply_registration(uuid, jsonb, text) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 6. Admin: review applications, approve or reject (each checks private.require_admin(), writes the audit log)
-- -----------------------------------------------------------------------------
create or replace function public.admin_list_registration_applications()
returns table (id bigint, email text, full_name text, mobile text, college text, city text, status text,
               submissions integer, submitted_at timestamptz, updated_at timestamptz, decided_at timestamptz,
               decided_by_email text, decision_note text, has_account boolean, allowed boolean, registered boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return query
  select a.id, a.email, a.full_name, a.mobile, a.details ->> 'college', a.details ->> 'city', a.status,
         a.submissions, a.submitted_at, a.updated_at, a.decided_at,
         (select u.email::text from auth.users u where u.id = a.decided_by), a.decision_note,
         exists (select 1 from auth.users u where lower(u.email) = a.email),
         exists (select 1 from private.registration_allowlist l where l.email = a.email),
         exists (select 1 from public.student_registrations s join auth.users u on u.id = s.user_id where lower(u.email) = a.email)
    from private.registration_applications a
   order by (a.status <> 'pending'), a.updated_at desc
   limit 2000;
end;
$$;
revoke all on function public.admin_list_registration_applications() from public, anon, authenticated;
grant execute on function public.admin_list_registration_applications() to authenticated;

create or replace function public.admin_get_registration_application(p_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object(
           'id', a.id, 'email', a.email, 'full_name', a.full_name, 'mobile', a.mobile, 'details', a.details,
           'status', a.status, 'submissions', a.submissions, 'submitted_at', a.submitted_at, 'updated_at', a.updated_at,
           'decided_at', a.decided_at, 'decision_note', a.decision_note,
           'decided_by_email', (select u.email from auth.users u where u.id = a.decided_by),
           'has_account', exists (select 1 from auth.users u where lower(u.email) = a.email),
           'allowed', exists (select 1 from private.registration_allowlist l where l.email = a.email),
           'registered', exists (select 1 from public.student_registrations s join auth.users u on u.id = s.user_id where lower(u.email) = a.email))
    into v
    from private.registration_applications a
   where a.id = p_id;
  if v is null then
    raise exception 'unknown_application' using errcode = '22023';
  end if;
  return v;
end;
$$;
revoke all on function public.admin_get_registration_application(bigint) from public, anon, authenticated;
grant execute on function public.admin_get_registration_application(bigint) to authenticated;

create or replace function public.admin_decide_registration_application(p_id bigint, p_decision text, p_note text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_app   private.registration_applications%rowtype;
  v_note  text := nullif(btrim(coalesce(p_note, '')), '');
  v_new   text;
begin
  if p_decision is null or p_decision not in ('approve', 'reject') then
    raise exception 'invalid_decision' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'invalid_note' using errcode = '22023';
  end if;
  select * into v_app from private.registration_applications where id = p_id for update;
  if not found then
    raise exception 'unknown_application' using errcode = '22023';
  end if;
  v_new := case p_decision when 'approve' then 'approved' else 'rejected' end;

  if p_decision = 'approve' then
    insert into private.registration_allowlist (email, source, note, added_by)
    values (v_app.email, 'approved', 'Application #' || v_app.id, v_admin)
    on conflict (email) do nothing;
  else
    -- Taking back an earlier approval: only if that email has not registered yet.
    delete from private.registration_allowlist l
     where l.email = v_app.email and l.source = 'approved'
       and not exists (select 1 from public.student_registrations s join auth.users u on u.id = s.user_id
                        where lower(u.email) = v_app.email);
  end if;

  update private.registration_applications a
     set status = v_new, decided_at = now(), decided_by = v_admin, decision_note = v_note
   where a.id = p_id;

  perform private.audit(v_admin, 'registration_' || p_decision, v_app.user_id,
                        jsonb_build_object('application_id', v_app.id, 'email', v_app.email, 'name', v_app.full_name,
                                           'before', v_app.status, 'after', v_new, 'note', v_note));
  return v_new;
end;
$$;
revoke all on function public.admin_decide_registration_application(bigint, text, text) from public, anon, authenticated;
grant execute on function public.admin_decide_registration_application(bigint, text, text) to authenticated;

-- -----------------------------------------------------------------------------
-- 7. Self-checks (any failure rolls back everything)
-- -----------------------------------------------------------------------------
do $$
begin
  if pg_get_functiondef('private.apply_registration(uuid, jsonb, text)'::regprocedure) not like '%registration_not_allowed%' then
    raise exception 'self-check: the registration step does not check the list';
  end if;
  if has_table_privilege('authenticated', 'private.registration_allowlist', 'select')
     or has_table_privilege('anon', 'private.registration_allowlist', 'select')
     or has_table_privilege('authenticated', 'private.registration_applications', 'select')
     or has_table_privilege('anon', 'private.registration_applications', 'select')
     or has_function_privilege('anon', 'private.registration_allowed(text)', 'execute')
     or has_function_privilege('authenticated', 'private.registration_allowed(text)', 'execute') then
    raise exception 'self-check: the list or the applications are reachable through the API';
  end if;
  if not has_function_privilege('anon', 'public.registration_email_allowed(text)', 'execute')
     or not has_function_privilege('anon', 'public.submit_registration_application(text, jsonb)', 'execute')
     or has_function_privilege('anon', 'public.admin_decide_registration_application(bigint, text, text)', 'execute') then
    raise exception 'self-check: function privileges';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
