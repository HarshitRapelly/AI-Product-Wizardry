-- =============================================================================
-- 20261130002100 — Student ID format: APW + OF|ON + MM + YY + 5-digit enrollment number
-- =============================================================================
-- Run AFTER 20261130001900 (registry, allocator, permanent-ID rules). Single transaction; re-runnable.
--
-- FORMAT  APW OF 11 26 00001  →  APWOF112600001     (Online: APWON012700001)
--   APW    AI Product Wizardry
--   OF/ON  Offline / Online learning mode
--   MM     month of registration (Asia/Kolkata), 01–12
--   YY     year of registration (Asia/Kolkata)
--   00001  enrollment number: one counter per mode and YEAR (it does not restart each month; it restarts
--          at 00001 when a new year begins), at least 5 digits (…, 99999, 100000, …)
--
-- WHAT CHANGES
--   * private.allocate_student_id() issues the new format, from NEW counters
--     private.student_id_seq_v3_<of|on>_<yyyy> (created here for 2026–2035, later years on first use),
--     so the first student under the new format gets …00001 on every database.
--   * private.student_id_registry: column id_month; scheme 'apw_mode_month_year'; the number key now
--     includes the scheme (the same counter number may exist once per format).
--   * private.student_id_fresh_start() also resets the new counters.
-- UNCHANGED: every rule of 1900 — database-only allocation, admins refused, Online refused while Online is
--   closed, an account keeps its ID, IDs are never reused or changed (registry guard), concurrency safety.
--   IDs already issued (APW + 7 digits, APWOF26001-style) stay exactly as they are and stay reserved.
--   student_registrations' format CHECK already accepts the new shape (APW + OF|ON + 2 digits + ≥3 digits).
--
-- ROLLBACK: supabase/rollback/20261130002100_student_id_month_format.down.sql
-- VERIFY:   supabase/tests/20261130002100_student_id_month_format_readonly_verification.sql
-- TESTS:    supabase/tests/student_id_registry_checks.sql, supabase/tests/student_id_concurrency/run.sh
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.allocate_student_id(uuid, text, timestamptz)') is null
     or to_regclass('private.student_id_registry') is null then
    raise exception '20261130001900 (student ID registry) must be applied first';
  end if;
end $$;

-- 1. Registry: the new scheme
alter table private.student_id_registry add column if not exists id_month smallint;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'student_id_registry_id_month_check'
                  and conrelid = 'private.student_id_registry'::regclass) then
    alter table private.student_id_registry add constraint student_id_registry_id_month_check check (id_month between 1 and 12);
  end if;
end $$;

alter table private.student_id_registry drop constraint if exists student_id_registry_scheme_check;
alter table private.student_id_registry add constraint student_id_registry_scheme_check
  check (scheme in ('apw_mode_month_year', 'apw_mode_year', 'legacy'));

alter table private.student_id_registry drop constraint if exists student_id_registry_shape_chk;
alter table private.student_id_registry add constraint student_id_registry_shape_chk check (
  (scheme = 'legacy' and student_code ~ '^APW[0-9]{7}$'
     and learning_mode is null and id_year is null and id_month is null and id_seq is null)
  or
  (scheme = 'apw_mode_year' and student_code ~ '^APW(OF|ON)[0-9]{2}[0-9]{3,}$'
     and learning_mode is not null and id_year is not null and id_month is null and id_seq is not null
     and student_code = 'APW' || case learning_mode when 'offline' then 'OF' else 'ON' end
                        || lpad((id_year % 100)::text, 2, '0')
                        || case when id_seq < 1000 then lpad(id_seq::text, 3, '0') else id_seq::text end)
  or
  (scheme = 'apw_mode_month_year' and student_code ~ '^APW(OF|ON)(0[1-9]|1[0-2])[0-9]{2}[0-9]{5,}$'
     and learning_mode is not null and id_year is not null and id_month is not null and id_seq is not null
     and student_code = 'APW' || case learning_mode when 'offline' then 'OF' else 'ON' end
                        || lpad(id_month::text, 2, '0') || lpad((id_year % 100)::text, 2, '0')
                        || case when id_seq < 100000 then lpad(id_seq::text, 5, '0') else id_seq::text end)
);

alter table private.student_id_registry drop constraint if exists student_id_registry_number_key;
alter table private.student_id_registry add constraint student_id_registry_number_key unique (scheme, learning_mode, id_year, id_seq);

comment on table private.student_id_registry is
  'Every student ID ever allocated, kept forever (no FK to the account; UPDATE/DELETE/TRUNCATE blocked). scheme apw_mode_month_year = APWOF112600001 (20261130002100); apw_mode_year = APWOF26001 (20261130001900); legacy = APW + 7 digits (0700).';

-- 2. Counters for the new format (one per mode and year)
create or replace function private.student_id_sequence_v3(p_mode text, p_year integer)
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
  v_name := format('student_id_seq_v3_%s_%s', lower(p_mode), p_year);
  if to_regclass('private.' || v_name) is null then
    perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:seq:' || v_name, 0));
    if to_regclass('private.' || v_name) is null then
      execute format('create sequence private.%I as integer start with 1 minvalue 1 no cycle', v_name);
      execute format('revoke all on sequence private.%I from public, anon, authenticated', v_name);
      execute format('comment on sequence private.%I is %L', v_name,
                     format('Student ID enrollment counter (APW%s MM %s): never reused.', p_mode, p_year));
    end if;
  end if;
  return 'private.' || v_name;
end;
$$;

comment on function private.student_id_sequence_v3(text, integer) is
  'Name of the enrollment counter for a mode (OF/ON) and year (format APWOF112600001); creates it on first use.';
revoke all on function private.student_id_sequence_v3(text, integer) from public, anon, authenticated;

do $$
declare y integer; m text;
begin
  for y in 2026 .. 2035 loop
    foreach m in array array['OF', 'ON'] loop
      perform private.student_id_sequence_v3(m, y);
    end loop;
  end loop;
end $$;

-- 3. Allocator: same rules as 1900, new format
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
    -- so the same number could otherwise come back with another month, e.g. after a fresh start).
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
  'Allocates (or returns the existing) permanent student ID APW + OF|ON + MM + YY + 5-digit enrollment number (one counter per mode and year); refuses administrators. Records it in private.student_id_registry.';
revoke all on function private.allocate_student_id(uuid, text, timestamptz) from public, anon, authenticated;

comment on function private.assign_student_code() is
  'BEFORE INSERT on public.student_registrations: assigns the permanent student ID (APWOF + MM + YY + 00001) from private.allocate_student_id; any supplied value is ignored.';

comment on column public.student_registrations.student_code is
  'Permanent unique student ID, assigned by the database at registration and never changed: APWOF112600001 format (20261130002100); IDs issued earlier (APWOF26001, APW + 7 digits) are kept. Every ID is recorded forever in private.student_id_registry.';

-- 4. Fresh start also resets the new counters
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
  lock table private.student_id_registry in exclusive mode;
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

comment on function private.student_id_fresh_start() is
  'Owner only (SQL Editor). When no student registration exists: releases the IDs of deleted accounts and resets all student ID counters (every format) to 1. IDs of existing accounts stay reserved.';
revoke all on function private.student_id_fresh_start() from public, anon, authenticated;

-- 5. Self-checks
do $$
begin
  if to_regclass('private.student_id_seq_v3_of_2026') is null or to_regclass('private.student_id_seq_v3_on_2027') is null then
    raise exception 'self-check: new counters missing';
  end if;
  if pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) not like '%apw_mode_month_year%' then
    raise exception 'self-check: allocator not updated';
  end if;
  if (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
       and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') <> 2 then
    raise exception 'self-check: registry guards are not enabled';
  end if;
  if has_function_privilege('authenticated', 'private.student_id_sequence_v3(text, integer)', 'execute')
     or has_function_privilege('anon', 'private.student_id_sequence_v3(text, integer)', 'execute')
     or has_sequence_privilege('authenticated', 'private.student_id_seq_v3_of_2026', 'usage')
     or has_function_privilege('authenticated', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute') then
    raise exception 'self-check: allocator or counters reachable through the API';
  end if;
  if exists (select 1 from public.student_registrations s
              where not exists (select 1 from private.student_id_registry r where r.student_code = s.student_code and r.user_id = s.user_id)) then
    raise exception 'self-check: a registration''s ID is not recorded';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
