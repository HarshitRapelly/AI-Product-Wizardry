-- =============================================================================
-- 20261130001900 — Permanent student IDs: APWOF26001 / APWON26001, never reused
-- =============================================================================
-- Run AFTER 20261121000300 + 20261121000700 (student_registrations.student_code, its triggers and
-- the APW generator) and 20261124001000 (private.admin_users / private.is_admin). Single
-- transaction; re-runnable (IF NOT EXISTS / CREATE OR REPLACE; the legacy backfill skips rows that
-- are already recorded).
--
-- FORMAT  APW + OF|ON + YY + NNN   e.g. APWOF26001
--   OF / ON  Offline / Online learning mode
--   YY       last two digits of the registration year (Asia/Kolkata date of created_at)
--   NNN      sequence number for that mode and year, at least three digits (…, 999, 1000, …)
--
-- HOW AN ID IS ALLOCATED (database only; the frontend never sends or chooses an ID)
--   * BEFORE INSERT on public.student_registrations (existing trigger
--     student_registrations_assign_student_code) → private.assign_student_code() →
--     private.allocate_student_id(user, mode, created_at). Any student_code a caller supplies is
--     ignored, as before.
--   * One counter per mode and year: a PostgreSQL SEQUENCE private.student_id_seq_<of|on>_<yyyy>.
--     A sequence number is never handed out twice, not even when the transaction that drew it
--     fails or rolls back. So a failed registration leaves a gap, and a number is never reused.
--     Sequences for 2026–2035 are created here; a later year's sequence is created on first use
--     (serialised by an advisory lock).
--   * Every allocated ID is written to private.student_id_registry in the same transaction. The
--     registry has NO foreign key to auth.users / profiles / student_registrations: deleting an
--     account, a profile or a registration never deletes or frees its ID. A trigger blocks every
--     UPDATE, DELETE and TRUNCATE on the registry (also from the SQL Editor).
--   * A student who already has an ID gets that same ID back (e.g. the "already registered" path,
--     or a registration row deleted and re-created for the same account); a per-account advisory
--     lock makes two simultaneous submissions of one account wait for each other.
--   * Concurrency: nextval() is atomic, so simultaneous registrations (40–50 at once) always get
--     different numbers. The registry's primary key, the UNIQUE (mode, year, number) key and
--     student_registrations' UNIQUE student_code remain the final guarantees.
--   * Never derived from counts of users, profiles or registrations.
--
-- WHO GETS AN ID
--   * Students only. private.is_admin(user) (private.admin_users, writable only by the project owner
--     in the SQL Editor) is checked before any number is drawn: an administrator account never
--     receives an ID and never consumes a number.
--   * Offline only while Online is closed (0200 / 0800 unchanged): a registration row with
--     learning_mode 'online' is refused before a number is drawn. The allocator supports 'online'
--     (APWON…) for a separately approved future change; nothing calls it with 'online' today.
--
-- EXISTING (HISTORICAL) IDS
--   Every existing student_code (APW + 7 digits, from 0700) is KEPT unchanged and recorded in the
--   registry as scheme 'legacy', so it stays reserved even after its account is deleted. The format
--   CHECK now accepts both shapes. If any existing code is neither shape, or already looks like the
--   new format, the migration stops (nothing is changed) and reports it.
--   IDs of accounts deleted BEFORE this migration were never recorded anywhere and cannot be
--   recovered; they cannot collide with the new format (different shape).
--
-- FRESH START (owner only, SQL Editor):  select private.student_id_fresh_start();
--   For a clean start (e.g. before launch, after all test students were deleted). Refuses while ANY
--   student registration exists. Releases the IDs of accounts that no longer exist and resets every
--   counter, so the next student gets APWOF<YY>001. IDs of accounts that still exist (e.g. an admin's
--   old student code) stay reserved and are skipped. Never runs automatically; not callable through the API.
--
-- ALSO
--   * private.new_student_code() (0700's random generator) is dropped: one ID system only.
--     private.student_code_seq (0300, unused since 0700) is left as it is.
--   * Unchanged: the immutability guard (student_code can never change), my_student_code(),
--     RLS on student_registrations, registration rules, Online lock, admin functions.
--
-- ROLLBACK: supabase/rollback/20261130001900_student_id_registry.down.sql (restores random APW
--   codes; keeps the registry and the sequences — allocated IDs stay reserved).
-- VERIFY:   supabase/tests/20261130001900_student_id_registry_readonly_verification.sql
-- TESTS:    supabase/tests/student_id_registry_checks.sql (rolled back),
--           supabase/tests/student_id_concurrency/ (parallel sessions)
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 0. Prerequisites and conflicts (stop instead of guessing)
-- -----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'student_registrations' and column_name = 'student_code') then
    raise exception '20261121000300 (student_code) must be applied first';
  end if;
  if to_regprocedure('private.is_admin(uuid)') is null then
    raise exception '20261124001000 (admin access) must be applied first';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.student_registrations'::regclass
                  and tgname = 'student_registrations_assign_student_code') then
    raise exception 'trigger student_registrations_assign_student_code is missing';
  end if;
  if exists (select 1 from public.student_registrations
              where student_code is null
                 or (student_code !~ '^APW[0-9]{7}$' and student_code !~ '^APW(OF|ON)[0-9]{2}[0-9]{3,}$')) then
    raise exception 'CONFLICT: % registration(s) have a student_code that is neither APW+7 digits nor the new format; nothing was changed',
      (select count(*) from public.student_registrations
        where student_code is null
           or (student_code !~ '^APW[0-9]{7}$' and student_code !~ '^APW(OF|ON)[0-9]{2}[0-9]{3,}$'));
  end if;
  if to_regclass('private.student_id_registry') is null
     and exists (select 1 from public.student_registrations where student_code ~ '^APW(OF|ON)') then
    raise exception 'CONFLICT: new-format student codes exist but no registry does; nothing was changed';
  end if;
end $$;

-- -----------------------------------------------------------------------------
-- 1. Registry of every allocated ID (permanent)
-- -----------------------------------------------------------------------------
create table if not exists private.student_id_registry (
  student_code   text        primary key,
  user_id        uuid        not null,          -- no foreign key on purpose: the record outlives the account
  scheme         text        not null check (scheme in ('apw_mode_year', 'legacy')),
  learning_mode  text        check (learning_mode in ('offline', 'online')),
  id_year        smallint    check (id_year between 2000 and 2099),
  id_seq         integer     check (id_seq >= 1),
  allocated_at   timestamptz not null default now(),
  constraint student_id_registry_user_key unique (user_id),
  constraint student_id_registry_number_key unique (learning_mode, id_year, id_seq),
  constraint student_id_registry_shape_chk check (
    (scheme = 'legacy' and student_code ~ '^APW[0-9]{7}$'
       and learning_mode is null and id_year is null and id_seq is null)
    or
    (scheme = 'apw_mode_year' and student_code ~ '^APW(OF|ON)[0-9]{2}[0-9]{3,}$'
       and learning_mode is not null and id_year is not null and id_seq is not null
       and student_code = 'APW' || case learning_mode when 'offline' then 'OF' else 'ON' end
                          || lpad((id_year % 100)::text, 2, '0')
                          || case when id_seq < 1000 then lpad(id_seq::text, 3, '0') else id_seq::text end)
  )
);

comment on table private.student_id_registry is
  'Every student ID ever allocated, kept forever (no FK to the account; UPDATE/DELETE/TRUNCATE blocked). scheme legacy = APW+7 digits from 0700; apw_mode_year = APWOF26001 format.';

alter table private.student_id_registry enable row level security;   -- no policies: unreachable through the API
revoke all on table private.student_id_registry from public, anon, authenticated;

create or replace function private.student_id_registry_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'student_id_permanent: allocated student IDs can never be changed or removed' using errcode = '42501';
end;
$$;

comment on function private.student_id_registry_guard() is
  'Blocks UPDATE, DELETE and TRUNCATE on private.student_id_registry: an allocated ID is permanent.';
revoke all on function private.student_id_registry_guard() from public, anon, authenticated;

drop trigger if exists student_id_registry_no_change on private.student_id_registry;
create trigger student_id_registry_no_change
  before update or delete on private.student_id_registry
  for each row execute function private.student_id_registry_guard();

drop trigger if exists student_id_registry_no_truncate on private.student_id_registry;
create trigger student_id_registry_no_truncate
  before truncate on private.student_id_registry
  for each statement execute function private.student_id_registry_guard();

-- -----------------------------------------------------------------------------
-- 2. Counters: one sequence per mode and year
-- -----------------------------------------------------------------------------
create or replace function private.student_id_sequence(p_mode text, p_year integer)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_name text;
begin
  if p_mode is null or p_mode not in ('OF', 'ON') or p_year is null or p_year not between 2000 and 2099 then
    raise exception 'student_id_invalid: mode % / year %', p_mode, p_year using errcode = '22023';
  end if;
  v_name := format('student_id_seq_%s_%s', lower(p_mode), p_year);
  if to_regclass('private.' || v_name) is null then
    -- first use of a year that was not created in advance: one session creates it, others wait
    perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:seq:' || v_name, 0));
    if to_regclass('private.' || v_name) is null then
      execute format('create sequence private.%I as integer start with 1 minvalue 1 no cycle', v_name);
      execute format('revoke all on sequence private.%I from public, anon, authenticated', v_name);
      execute format('comment on sequence private.%I is %L', v_name,
                     format('Student ID counter: %s, %s. Never reset; numbers are never reused.', p_mode, p_year));
    end if;
  end if;
  return 'private.' || v_name;
end;
$$;

comment on function private.student_id_sequence(text, integer) is
  'Name of the counter sequence for a mode (OF/ON) and year; creates it on first use.';
revoke all on function private.student_id_sequence(text, integer) from public, anon, authenticated;

do $$
declare y integer; m text;
begin
  for y in 2026 .. 2035 loop
    foreach m in array array['OF', 'ON'] loop
      perform private.student_id_sequence(m, y);
    end loop;
  end loop;
end $$;

-- -----------------------------------------------------------------------------
-- 3. Allocator (private; not callable through the API)
-- -----------------------------------------------------------------------------
create or replace function private.allocate_student_id(p_user uuid, p_learning_mode text, p_at timestamptz default now())
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_existing text;
  v_mode     text;
  v_year     integer;
  v_seq      text;
  v_n        bigint;
  v_code     text;
  v_try      integer := 0;
begin
  if p_user is null then
    raise exception 'student_id_invalid: an account is required' using errcode = '22023';
  end if;
  -- Trusted server-side role: administrators never receive (or consume) a student ID.
  if private.is_admin(p_user) then
    raise exception 'student_id_admin: administrator accounts do not receive a student ID' using errcode = '42501';
  end if;

  -- One allocation per account at a time; an account that already has an ID keeps it.
  perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:user:' || p_user::text, 0));
  select r.student_code into v_existing from private.student_id_registry r where r.user_id = p_user;
  if v_existing is not null then
    return v_existing;
  end if;

  v_mode := case p_learning_mode when 'offline' then 'OF' when 'online' then 'ON' end;
  if v_mode is null then
    raise exception 'student_id_invalid: learning mode %', coalesce(p_learning_mode, 'NULL') using errcode = '22023';
  end if;
  v_year := extract(year from (coalesce(p_at, now()) at time zone 'Asia/Kolkata'))::integer;
  v_seq  := private.student_id_sequence(v_mode, v_year);

  loop
    v_try := v_try + 1;
    v_n := nextval(v_seq::regclass);   -- atomic; never returns the same number twice
    v_code := 'APW' || v_mode || lpad((v_year % 100)::text, 2, '0')
              || case when v_n < 1000 then lpad(v_n::text, 3, '0') else v_n::text end;
    -- Belt and braces: skip any number already recorded (e.g. if a counter were ever reset by hand).
    exit when not exists (select 1 from private.student_id_registry r where r.student_code = v_code)
          and not exists (select 1 from public.student_registrations s where s.student_code = v_code);
    if v_try >= 100000 then
      raise exception 'student_id_unavailable: no free student ID found' using errcode = 'P0001';
    end if;
  end loop;

  insert into private.student_id_registry (student_code, user_id, scheme, learning_mode, id_year, id_seq)
  values (v_code, p_user, 'apw_mode_year', case v_mode when 'OF' then 'offline' else 'online' end, v_year, v_n);
  return v_code;
end;
$$;

comment on function private.allocate_student_id(uuid, text, timestamptz) is
  'Allocates (or returns the existing) permanent student ID APW + OF|ON + YY + NNN for a student account; refuses administrators. Records it in private.student_id_registry.';
revoke all on function private.allocate_student_id(uuid, text, timestamptz) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. The existing BEFORE INSERT trigger now uses the allocator
-- -----------------------------------------------------------------------------
create or replace function private.assign_student_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.is_admin(new.user_id) then
    raise exception 'student_id_admin: administrator accounts cannot register as students' using errcode = '42501';
  end if;
  -- Online registration is closed (0200 / 0800): only Offline registrations receive an ID.
  -- APWON IDs need a separately approved change that opens Online registration.
  if new.learning_mode = 'online' then
    raise exception 'student_id_online_closed: Online registration is closed' using errcode = '42501';
  end if;
  new.student_code := private.allocate_student_id(new.user_id, 'offline', coalesce(new.created_at, now()));
  return new;
end;
$$;

comment on function private.assign_student_code() is
  'BEFORE INSERT on public.student_registrations: assigns the permanent student ID (APWOF + YY + NNN) from private.allocate_student_id; any supplied value is ignored.';
revoke all on function private.assign_student_code() from public, anon, authenticated;

-- One generator only: 0700's random generator is no longer used.
drop function if exists private.new_student_code();

-- -----------------------------------------------------------------------------
-- 5. Format CHECK: historical APW + 7 digits, or the new format
-- -----------------------------------------------------------------------------
alter table public.student_registrations drop constraint if exists student_registrations_student_code_format_chk;
alter table public.student_registrations
  add constraint student_registrations_student_code_format_chk
  check (student_code ~ '^APW[0-9]{7}$' or student_code ~ '^APW(OF|ON)[0-9]{2}[0-9]{3,}$');

comment on column public.student_registrations.student_code is
  'Permanent unique student ID, assigned by the database at registration and never changed: APWOF26001 format (20261130001900); earlier students keep APW + 7 digits. Every ID is recorded forever in private.student_id_registry.';

-- -----------------------------------------------------------------------------
-- 6. Record every existing ID (kept unchanged) as legacy
-- -----------------------------------------------------------------------------
insert into private.student_id_registry (student_code, user_id, scheme, allocated_at)
select s.student_code, s.user_id, 'legacy', s.created_at
  from public.student_registrations s
 where s.student_code ~ '^APW[0-9]{7}$'
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 7. Fresh start (owner only): when no student is registered, numbering starts again at 001
-- -----------------------------------------------------------------------------
create or replace function private.student_id_fresh_start()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_released integer;
  v_reset    integer := 0;
  v_seq      record;
begin
  if (select auth.uid()) is not null then
    raise exception 'student_id_fresh_start: run it in the SQL Editor' using errcode = '42501';
  end if;
  if exists (select 1 from public.student_registrations) then
    raise exception 'student_id_fresh_start: % student registration(s) still exist; delete every student account first (admins are kept)',
      (select count(*) from public.student_registrations) using errcode = '55000';
  end if;
  lock table private.student_id_registry in exclusive mode;     -- no allocation while this runs
  alter table private.student_id_registry disable trigger student_id_registry_no_change;
  delete from private.student_id_registry r where not exists (select 1 from auth.users u where u.id = r.user_id);
  get diagnostics v_released = row_count;
  alter table private.student_id_registry enable trigger student_id_registry_no_change;
  for v_seq in
    select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'private' and c.relkind = 'S' and c.relname ~ '^student_id_seq_(of|on)_[0-9]{4}$'
  loop
    execute format('alter sequence private.%I restart with 1', v_seq.relname);   -- transactional
    v_reset := v_reset + 1;
  end loop;
  return jsonb_build_object('released_ids', v_released, 'counters_reset', v_reset,
                            'kept_ids', (select count(*) from private.student_id_registry));
end;
$$;

comment on function private.student_id_fresh_start() is
  'Owner only (SQL Editor). When no student registration exists: releases the IDs of deleted accounts and resets all student ID counters to 001. IDs of existing accounts stay reserved.';
revoke all on function private.student_id_fresh_start() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 8. Self-checks (any failure rolls back everything)
-- -----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from public.student_registrations s
              where not exists (select 1 from private.student_id_registry r
                                 where r.student_code = s.student_code and r.user_id = s.user_id)) then
    raise exception 'self-check: a registration''s student_code is not recorded in the registry for that account';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.student_registrations'::regclass
                  and tgname = 'student_registrations_student_code_guard' and tgenabled = 'O') then
    raise exception 'self-check: immutability guard is not enabled';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.student_registrations'::regclass
                  and tgname = 'student_registrations_assign_student_code' and tgenabled = 'O') then
    raise exception 'self-check: assign trigger is not enabled';
  end if;
  if (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
       and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') <> 2 then
    raise exception 'self-check: registry guards are not enabled';
  end if;
  if to_regclass('private.student_id_seq_of_2026') is null or to_regclass('private.student_id_seq_on_2026') is null then
    raise exception 'self-check: 2026 counters missing';
  end if;
  if to_regprocedure('private.new_student_code()') is not null then
    raise exception 'self-check: the old generator still exists';
  end if;
  if has_function_privilege('authenticated', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute')
     or has_function_privilege('anon', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute')
     or has_table_privilege('authenticated', 'private.student_id_registry', 'select')
     or has_table_privilege('anon', 'private.student_id_registry', 'select')
     or has_sequence_privilege('authenticated', 'private.student_id_seq_of_2026', 'usage')
     or has_sequence_privilege('anon', 'private.student_id_seq_of_2026', 'usage')
     or has_function_privilege('authenticated', 'private.student_id_fresh_start()', 'execute')
     or has_function_privilege('anon', 'private.student_id_fresh_start()', 'execute') then
    raise exception 'self-check: allocator, registry or counters reachable through the API';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
