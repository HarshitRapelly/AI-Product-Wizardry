-- =============================================================================
-- 20261130002200 — Student ID numbering restarts at 00001 when every student has been removed
-- =============================================================================
-- Run AFTER 20261130002100. Single transaction; re-runnable.
--
-- RULE (requested 30 Nov 2026)
--   * While at least ONE student registration exists, numbering continues and nothing is reused:
--     10 students, 9 deleted → the next student gets …00011, and the remaining student's ID never changes.
--   * When NO student registration exists (every student account was removed; admins never have one),
--     the next registration starts numbering again: the IDs of deleted accounts are released, every counter
--     restarts, and that student gets …00001. This happens automatically inside the allocator — no manual step.
--     IDs still held by existing accounts stay reserved and are skipped.
--   * private.student_id_fresh_start() (owner, SQL Editor) still exists and does the same on demand.
--
-- HOW
--   private.student_id_reset_counters(): the reset itself (release IDs of deleted accounts, restart every
--     counter). Internal; not callable through the API. Transactional: if the registration fails, the reset
--     is undone with it.
--   private.allocate_student_id(): before drawing a number, if no student registration exists, it takes a
--     transaction lock, checks again, and runs the reset. Two registrations arriving at the same moment cannot
--     both reset: the second waits, then sees the first and continues normally.
--   Everything else is the 2100 allocator unchanged (format APW + OF|ON + MM + YY + NNNNN, admins refused,
--   an account keeps its ID, a number used in the same mode and year is skipped).
--
-- ROLLBACK: supabase/rollback/20261130002200_student_id_auto_restart.down.sql
-- VERIFY:   supabase/tests/20261130002200_student_id_auto_restart_readonly_verification.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.student_id_sequence_v3(text, integer)') is null then
    raise exception '20261130002100 (student ID month format) must be applied first';
  end if;
end $$;

-- 1. The reset (internal)
create or replace function private.student_id_reset_counters()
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
  lock table private.student_id_registry in exclusive mode;     -- no allocation while this runs
  alter table private.student_id_registry disable trigger student_id_registry_no_change;
  delete from private.student_id_registry r where not exists (select 1 from auth.users u where u.id = r.user_id);
  get diagnostics v_released = row_count;
  alter table private.student_id_registry enable trigger student_id_registry_no_change;
  for v_seq in
    select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'private' and c.relkind = 'S' and c.relname ~ '^student_id_seq_(v3_)?(of|on)_[0-9]{4}$'
  loop
    execute format('alter sequence private.%I restart with 1', v_seq.relname);   -- transactional
    v_reset := v_reset + 1;
  end loop;
  return jsonb_build_object('released_ids', v_released, 'counters_reset', v_reset,
                            'kept_ids', (select count(*) from private.student_id_registry));
end;
$$;

comment on function private.student_id_reset_counters() is
  'Internal: releases the IDs of deleted accounts and restarts every student ID counter. Used automatically by allocate_student_id when no student registration exists, and by student_id_fresh_start().';
revoke all on function private.student_id_reset_counters() from public, anon, authenticated;

-- 2. Manual fresh start: same checks as before, now using the shared reset
create or replace function private.student_id_fresh_start()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is not null then
    raise exception 'student_id_fresh_start: run it in the SQL Editor' using errcode = '42501';
  end if;
  if exists (select 1 from public.student_registrations) then
    raise exception 'student_id_fresh_start: % student registration(s) still exist; delete every student account first (admins are kept)',
      (select count(*) from public.student_registrations) using errcode = '55000';
  end if;
  return private.student_id_reset_counters();
end;
$$;

comment on function private.student_id_fresh_start() is
  'Owner only (SQL Editor). When no student registration exists: releases the IDs of deleted accounts and resets all student ID counters to 1 (the allocator also does this automatically). IDs of existing accounts stay reserved.';
revoke all on function private.student_id_fresh_start() from public, anon, authenticated;

-- 3. Allocator: 2100 + automatic restart when no student is registered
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
  v_local    timestamp;
  v_year     integer;
  v_month    integer;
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

  -- One allocation per account at a time; an account that already has an ID keeps it (any format).
  perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:user:' || p_user::text, 0));
  select r.student_code into v_existing from private.student_id_registry r where r.user_id = p_user;
  if v_existing is not null then
    return v_existing;
  end if;

  v_mode := case p_learning_mode when 'offline' then 'OF' when 'online' then 'ON' end;
  if v_mode is null then
    raise exception 'student_id_invalid: learning mode %', coalesce(p_learning_mode, 'NULL') using errcode = '22023';
  end if;

  -- Every student removed → numbering starts again at 00001 (20261130002200). Checked again under a lock,
  -- so two registrations arriving together cannot both restart it.
  if not exists (select 1 from public.student_registrations) then
    perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:restart', 0));
    if not exists (select 1 from public.student_registrations) then
      perform private.student_id_reset_counters();
    end if;
  end if;

  v_local := coalesce(p_at, now()) at time zone 'Asia/Kolkata';
  v_year  := extract(year from v_local)::integer;
  v_month := extract(month from v_local)::integer;
  v_seq   := private.student_id_sequence_v3(v_mode, v_year);

  loop
    v_try := v_try + 1;
    v_n := nextval(v_seq::regclass);   -- atomic; never returns the same number twice
    v_code := 'APW' || v_mode || lpad(v_month::text, 2, '0') || lpad((v_year % 100)::text, 2, '0')
              || case when v_n < 100000 then lpad(v_n::text, 5, '0') else v_n::text end;
    -- Skip a code already taken, or a number already used in this mode and year (the month differs,
    -- so the same number could otherwise come back with another month).
    exit when not exists (select 1 from private.student_id_registry r
                           where r.student_code = v_code
                              or (r.scheme = 'apw_mode_month_year' and r.learning_mode = case v_mode when 'OF' then 'offline' else 'online' end
                                  and r.id_year = v_year and r.id_seq = v_n))
          and not exists (select 1 from public.student_registrations s where s.student_code = v_code);
    if v_try >= 100000 then
      raise exception 'student_id_unavailable: no free student ID found' using errcode = 'P0001';
    end if;
  end loop;

  insert into private.student_id_registry (student_code, user_id, scheme, learning_mode, id_year, id_month, id_seq)
  values (v_code, p_user, 'apw_mode_month_year', case v_mode when 'OF' then 'offline' else 'online' end, v_year, v_month, v_n);
  return v_code;
end;
$$;

comment on function private.allocate_student_id(uuid, text, timestamptz) is
  'Allocates (or returns the existing) permanent student ID APW + OF|ON + MM + YY + 5-digit number (one counter per mode and year); numbering restarts at 1 when no student registration exists; refuses administrators.';
revoke all on function private.allocate_student_id(uuid, text, timestamptz) from public, anon, authenticated;

-- 4. Self-checks
do $$
begin
  if pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) not like '%student_id_reset_counters%'
     or pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) not like '%apw_mode_month_year%' then
    raise exception 'self-check: allocator not updated';
  end if;
  if has_function_privilege('authenticated', 'private.student_id_reset_counters()', 'execute')
     or has_function_privilege('anon', 'private.student_id_reset_counters()', 'execute')
     or has_function_privilege('authenticated', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute') then
    raise exception 'self-check: reset or allocator reachable through the API';
  end if;
  if (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
       and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') <> 2 then
    raise exception 'self-check: registry guards are not enabled';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
