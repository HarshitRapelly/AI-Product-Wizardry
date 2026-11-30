-- =============================================================================
-- ROLLBACK of 20261130001900 — back to random APW + 7-digit student codes (0700 behaviour)
-- =============================================================================
-- Single transaction. What it does:
--   * Re-creates private.new_student_code() (0700) and points private.assign_student_code() back at
--     it. Difference from 0700, on purpose: a new code is also checked against, and recorded in,
--     private.student_id_registry, and an account that already has an ID keeps it. So no allocated
--     ID (old or new format) can ever be handed out again, even after this rollback.
--   * Drops private.allocate_student_id(), private.student_id_sequence() and private.student_id_fresh_start().
--   * Restores the 0700 format CHECK (APW + 7 digits) ONLY if no new-format ID was ever issued;
--     otherwise the wider CHECK stays, because issued IDs must never change.
-- What it deliberately KEEPS:
--   * private.student_id_registry (with its UPDATE/DELETE/TRUNCATE guard) and every row in it,
--   * the counter sequences private.student_id_seq_<of|on>_<yyyy> (their positions),
--   * every student's student_code (no ID is changed or freed).
-- Deploy the previous frontend only if it can display the codes that exist (the current frontend
-- accepts both formats).
-- =============================================================================

begin;

create or replace function private.new_student_code()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_try  integer := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended('aiw:student_code', 0));
  loop
    v_try := v_try + 1;
    v_code := 'APW' || (1000000 + (('x' || lpad(encode(extensions.gen_random_bytes(6), 'hex'), 16, '0'))::bit(64)::bigint % 9000000))::text;
    exit when not exists (select 1 from public.student_registrations s where s.student_code = v_code)
          and not exists (select 1 from private.student_id_registry r where r.student_code = v_code);
    if v_try >= 100 then
      raise exception 'student_code_unavailable: could not allocate a unique student code' using errcode = 'P0001';
    end if;
  end loop;
  return v_code;
end;
$$;

comment on function private.new_student_code() is
  'Returns an unused student code APW + 7 secure random digits (never one recorded in private.student_id_registry).';
revoke all on function private.new_student_code() from public, anon, authenticated;

create or replace function private.assign_student_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing text;
begin
  perform pg_advisory_xact_lock(hashtextextended('aiw:student_id:user:' || new.user_id::text, 0));
  select r.student_code into v_existing from private.student_id_registry r where r.user_id = new.user_id;
  if v_existing is not null then
    new.student_code := v_existing;      -- an account keeps its ID
    return new;
  end if;
  new.student_code := private.new_student_code();
  insert into private.student_id_registry (student_code, user_id, scheme)
  values (new.student_code, new.user_id, 'legacy');
  return new;
end;
$$;

comment on function private.assign_student_code() is
  'BEFORE INSERT on public.student_registrations: assigns the permanent student_code (APW + 7 digits) and records it in private.student_id_registry.';
revoke all on function private.assign_student_code() from public, anon, authenticated;

drop function if exists private.allocate_student_id(uuid, text, timestamptz);
drop function if exists private.student_id_sequence(text, integer);
drop function if exists private.student_id_fresh_start();

do $$
begin
  if not exists (select 1 from public.student_registrations where student_code ~ '^APW(OF|ON)')
     and not exists (select 1 from private.student_id_registry where scheme = 'apw_mode_year') then
    alter table public.student_registrations drop constraint if exists student_registrations_student_code_format_chk;
    alter table public.student_registrations
      add constraint student_registrations_student_code_format_chk check (student_code ~ '^APW[0-9]{7}$');
  else
    raise notice 'New-format IDs were issued: the format CHECK keeps accepting them (IDs never change).';
  end if;
end $$;

comment on column public.student_registrations.student_code is
  'Permanent unique student ID: APW + 7 digits (e.g. APW4829175); IDs issued while 20261130001900 was applied (APWOF26001 format) are kept. Recorded in private.student_id_registry.';

do $$
begin
  if to_regprocedure('private.allocate_student_id(uuid, text, timestamptz)') is not null then
    raise exception 'rollback self-check: allocator still exists';
  end if;
  if to_regclass('private.student_id_registry') is null then
    raise exception 'rollback self-check: the registry must be kept';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
