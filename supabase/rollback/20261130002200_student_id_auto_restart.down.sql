-- =============================================================================
-- ROLLBACK of 20261130002200 — numbering no longer restarts automatically
-- =============================================================================
-- Restores the 20261130002100 allocator and fresh start (copied verbatim from that migration) and drops
-- private.student_id_reset_counters(). Issued IDs and the counters' positions are not changed.
-- =============================================================================

begin;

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

drop function if exists private.student_id_reset_counters();

do $$
begin
  if pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) like '%student_id_reset_counters%' then
    raise exception 'rollback self-check: allocator still restarts automatically';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
