-- =============================================================================
-- 20261130001900 + 20261130002100 + 20261130002200 behaviour test — permanent student IDs (APWOF112600001 format:
-- APW + OF|ON + MM + YY + 5-digit enrollment number, one counter per mode and year)
-- Run AFTER 20261130001900. Local / staging only. Everything runs inside one transaction and is
-- ROLLED BACK. Ends with the notice "ALL STUDENT ID REGISTRY CHECKS PASSED".
--
-- Deterministic numbering uses test years 2091–2095 (via the registration's created_at, the same
-- trigger path as a real registration): their counters are created inside this transaction and
-- disappear with the rollback. Check 15 (the real path, current year) runs after check 16's fresh
-- start, whose counter restart is transactional, so the real counters are not touched either.
--
-- Checks (numbers match the requested test list):
--   1/2 first and second Offline students get …001 / …002     3 Online has its own counter
--   4   deleting student 8 changes nobody else's ID             5 the next student gets …011
--   6   a deleted account's ID is never released               7 a deleted profile's ID is never released
--   8   admins get no ID and consume no number                  9 students cannot change IDs (API + owner)
--   10  300 registrations → 300 distinct sequential IDs (parallel sessions: student_id_concurrency/)
--   11  a failed registration's number is never reused          12 a new year starts at 001
--   13  Online stays closed                                      14 historical IDs intact
--   15  the real registration path (apply_registration): after a fresh start the first student of the
--       year gets …001, the next …002; the "already registered" path returns the same ID
--   16  fresh start: refused while students are registered; then releases deleted accounts' IDs and
--       restarts every counter (existing accounts keep their IDs)
--   17  automatic restart (2200): with one student left, numbering continues and that student keeps their
--       ID; once every student account is deleted, the next registration gets …00001 with no manual step
-- =============================================================================

begin;
-- Since 20261130002300 only listed emails can register; this suite's example students use the owner-only
-- test switch (transaction-local; it cannot be set through the API).
select set_config('aiw.registration_allowlist_bypass', 'on', true);

-- Helpers (temporary: they vanish with the transaction)
create function pg_temp.mkuser(p_id uuid, p_email text) returns void language sql as $$
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', p_email,
          jsonb_build_object('full_name', 'ID test'), now(), now());
$$;
create function pg_temp.uid(p_n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-8019-' || lpad(p_n::text, 12, '0'))::uuid;
$$;
-- Registers through the trigger path with a chosen registration time; returns the assigned ID.
create function pg_temp.reg(p_user uuid, p_at timestamptz, p_mode text default 'offline', p_supplied text default null) returns text
language plpgsql as $$
declare v text;
begin
  insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study,
    graduation_year, agreed_to_code_of_conduct, registration_source, learning_mode, student_code, created_at, updated_at)
  values (p_user, '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 2027, true, 'completion', p_mode, p_supplied, p_at, p_at)
  returning student_code into v;
  return v;
end $$;
-- The expected ID: APW + mode + registration month and year (India time) + 5-digit number.
create function pg_temp.code(p_mode text, p_at timestamptz, p_n integer) returns text language sql immutable as $$
  select 'APW' || p_mode || to_char(p_at at time zone 'Asia/Kolkata', 'MMYY')
         || case when p_n < 100000 then lpad(p_n::text, 5, '0') else p_n::text end;
$$;
create function pg_temp.last_value(p_seq text) returns bigint language plpgsql as $$
declare v bigint; called boolean;
begin
  execute format('select last_value, is_called from %s', p_seq) into v, called;
  return case when called then v else 0 end;
end $$;

-- Snapshot of the existing (historical) registrations before anything happens
create temporary table id_before on commit drop as
  select user_id, student_code from public.student_registrations;

do $$ begin
  perform pg_temp.mkuser(pg_temp.uid(n), 'idtest-' || n || '@example.test') from generate_series(1, 40) n;
end $$;

-- ---------------------------------------------------------------------------
-- 1, 2: ten Offline students (March 2091) → APWOF039100001 … APWOF039100010, in order
-- ---------------------------------------------------------------------------
do $$
declare i integer; v text;
begin
  for i in 1 .. 10 loop
    v := pg_temp.reg(pg_temp.uid(i), '2091-03-01 10:00:00+05:30');
    if v <> pg_temp.code('OF', '2091-03-01 10:00:00+05:30', i) then
      raise exception 'FAIL 1/2: student % got %', i, v;
    end if;
  end loop;
  -- a supplied student_code is ignored
  v := pg_temp.reg(pg_temp.uid(20), '2091-03-01 10:00:00+05:30', 'offline', 'APWOF91999');
  if v <> pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 11) then raise exception 'FAIL: supplied code kept or wrong number (%)', v; end if;
  -- give student 20's number back to the story below: 11 is now used, so the "next after deletion" is 012
end $$;

-- ---------------------------------------------------------------------------
-- 3: Online has its own counter (allocator directly; registration stays Offline-only, see 13)
-- ---------------------------------------------------------------------------
do $$
declare a text; b text; c text;
begin
  a := private.allocate_student_id(pg_temp.uid(21), 'online', '2091-05-01 09:00:00+05:30');
  b := private.allocate_student_id(pg_temp.uid(22), 'online', '2091-05-01 09:00:00+05:30');
  if a <> pg_temp.code('ON', '2091-05-01 09:00:00+05:30', 1) or b <> pg_temp.code('ON', '2091-05-01 09:00:00+05:30', 2) then raise exception 'FAIL 3: online IDs % %', a, b; end if;
  c := pg_temp.reg(pg_temp.uid(23), '2091-05-02 09:00:00+05:30');
  if c <> pg_temp.code('OF', '2091-05-02 09:00:00+05:30', 12) then raise exception 'FAIL 3: Online allocations moved the Offline counter (%)', c; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4, 5, 6: student 8 deletes their account
-- ---------------------------------------------------------------------------
create temporary table id_before_delete on commit drop as
  select user_id, student_code from public.student_registrations where user_id in (select pg_temp.uid(n) from generate_series(1, 10) n);

delete from auth.users where id = pg_temp.uid(8);

do $$
declare v text;
begin
  if exists (select 1 from public.student_registrations where user_id = pg_temp.uid(8)) then
    raise exception 'FAIL 4: registration of the deleted account still exists (cascade expected)';
  end if;
  if exists (select 1 from id_before_delete b join public.student_registrations s on s.user_id = b.user_id
              where s.student_code <> b.student_code)
     or (select count(*) from public.student_registrations where user_id in (select pg_temp.uid(n) from generate_series(1, 10) n)) <> 9 then
    raise exception 'FAIL 4: another student''s ID changed';
  end if;
  if not exists (select 1 from private.student_id_registry where student_code = pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 8) and user_id = pg_temp.uid(8)) then
    raise exception 'FAIL 6: the deleted account''s ID left the registry';
  end if;
  v := pg_temp.reg(pg_temp.uid(24), '2091-06-01 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-06-01 09:00:00+05:30', 13) then raise exception 'FAIL 5: next student after deletion got % (expected number 00013 = next unused, never 00008)', v; end if;
  -- the reserved number cannot be taken over by hand either
  begin
    insert into private.student_id_registry (student_code, user_id, scheme, learning_mode, id_year, id_month, id_seq)
    values (pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 8), pg_temp.uid(25), 'apw_mode_month_year', 'offline', 2091, 3, 8);
    raise exception 'FAIL 6: a deleted account''s ID could be recorded for someone else';
  exception when unique_violation then null;
  end;
end $$;

-- The literal scenario from the request: 10 students (Feb 2092), student 8 deletes, next = APWOF029200011
do $$
declare i integer; v text;
begin
  for i in 1 .. 10 loop
    perform pg_temp.mkuser(pg_temp.uid(100 + i), 'idtest-b' || i || '@example.test');
    v := pg_temp.reg(pg_temp.uid(100 + i), '2092-02-01 10:00:00+05:30');
    if v <> pg_temp.code('OF', '2092-02-01 10:00:00+05:30', i) then raise exception 'FAIL 1/2 (2092): student % got %', i, v; end if;
  end loop;
  delete from auth.users where id = pg_temp.uid(108);
  perform pg_temp.mkuser(pg_temp.uid(111), 'idtest-b11@example.test');
  v := pg_temp.reg(pg_temp.uid(111), '2092-02-02 10:00:00+05:30');
  if v <> pg_temp.code('OF', '2092-02-02 10:00:00+05:30', 11) then raise exception 'FAIL 5: expected APWOF029200011, got %', v; end if;
  if exists (select 1 from public.student_registrations where student_code = pg_temp.code('OF', '2092-02-01 10:00:00+05:30', 8)) then
    raise exception 'FAIL 6: APWOF029200008 was reused';
  end if;
  for i in 1 .. 10 loop
    continue when i = 8;
    if (select student_code from public.student_registrations where user_id = pg_temp.uid(100 + i)) <> pg_temp.code('OF', '2092-02-01 10:00:00+05:30', i) then
      raise exception 'FAIL 4 (2092): student % changed', i;
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 7: deleting a profile never releases the ID; re-registering the same account keeps its ID
-- ---------------------------------------------------------------------------
do $$
declare v text;
begin
  delete from public.profiles where id = pg_temp.uid(9);
  if not exists (select 1 from private.student_id_registry where student_code = pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 9) and user_id = pg_temp.uid(9)) then
    raise exception 'FAIL 7: the ID left the registry after the profile was deleted';
  end if;
  v := pg_temp.reg(pg_temp.uid(26), '2091-06-02 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-06-02 09:00:00+05:30', 14) then raise exception 'FAIL 7: next student got % (expected number 00014)', v; end if;
  -- registration row of student 10 removed and created again for the same account → same ID
  delete from public.student_registrations where user_id = pg_temp.uid(10);
  v := pg_temp.reg(pg_temp.uid(10), '2091-07-01 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 10) then raise exception 'FAIL 7: the same account did not get its own ID back (%)', v; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 8: administrators never receive an ID and never consume a number
-- ---------------------------------------------------------------------------
do $$
declare before_of bigint; before_on bigint; v text;
begin
  perform pg_temp.mkuser(pg_temp.uid(41), 'idtest-admin@example.test');
  before_of := pg_temp.last_value('private.student_id_seq_v3_of_2091');
  before_on := pg_temp.last_value('private.student_id_seq_v3_on_2091');
  insert into private.admin_users (user_id, note) values (pg_temp.uid(41), 'id test');
  begin
    perform pg_temp.reg(pg_temp.uid(41), '2091-08-01 09:00:00+05:30');
    raise exception 'FAIL 8: an admin registered as a student';
  exception when insufficient_privilege then
    if sqlerrm not like 'student_id_admin:%' then raise exception 'FAIL 8: wrong error %', sqlerrm; end if;
  end;
  begin
    perform private.allocate_student_id(pg_temp.uid(41), 'offline', '2091-08-01 09:00:00+05:30');
    raise exception 'FAIL 8: the allocator gave an admin an ID';
  exception when insufficient_privilege then null;
  end;
  begin
    perform private.apply_registration(pg_temp.uid(41),
      '{"full_name":"Admin","mobile":"9000000041","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"ADM-41"}',
      'completion');
    raise exception 'FAIL 8: an admin completed a student registration';
  exception when insufficient_privilege then null;
  end;
  delete from private.admin_users where user_id = pg_temp.uid(41);   -- admin removal
  delete from auth.users where id = pg_temp.uid(41);                  -- admin account deletion
  if pg_temp.last_value('private.student_id_seq_v3_of_2091') <> before_of or pg_temp.last_value('private.student_id_seq_v3_on_2091') <> before_on
     or exists (select 1 from private.student_id_registry where user_id = pg_temp.uid(41)) then
    raise exception 'FAIL 8: admin creation / attempts / deletion consumed a student number';
  end if;
  v := pg_temp.reg(pg_temp.uid(27), '2091-08-02 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-08-02 09:00:00+05:30', 15) then raise exception 'FAIL 8: next student got % (expected number 00015)', v; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 9: students cannot read the registry, call the allocator or change any ID
-- ---------------------------------------------------------------------------
-- (literal ids here: the API role cannot call the temporary helpers)
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8019-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare n integer;
begin
  begin
    update public.student_registrations set student_code = 'APWOF91999' where user_id = '00000000-0000-4000-8019-000000000001'::uuid;
    get diagnostics n = row_count;
    if n > 0 then raise exception 'FAIL 9: a student changed their ID'; end if;
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from private.student_id_registry;
    raise exception 'FAIL 9: a student can read the registry';
  exception when insufficient_privilege then null;
  end;
  begin
    perform private.allocate_student_id('00000000-0000-4000-8019-000000000001'::uuid, 'offline', now());
    raise exception 'FAIL 9: a student can call the allocator';
  exception when insufficient_privilege then null;
  end;
  begin
    perform nextval('private.student_id_seq_v3_of_2026');
    raise exception 'FAIL 9: a student can draw from a counter';
  exception when insufficient_privilege then null;
  end;
  if public.my_student_code() <> 'APWOF039100001' then raise exception 'FAIL 9: my_student_code() returned %', public.my_student_code(); end if;
end $$;
reset role;
do $$
begin
  -- not even the owner (SQL Editor) can change an issued ID or edit/delete/truncate the registry
  begin
    update public.student_registrations set student_code = 'APWOF91998' where user_id = pg_temp.uid(1);
    raise exception 'FAIL 9: owner changed an ID';
  exception when insufficient_privilege then
    if sqlerrm not like 'student_code_locked:%' then raise exception 'FAIL 9: wrong error %', sqlerrm; end if;
  end;
  begin
    update private.student_id_registry set user_id = pg_temp.uid(2) where student_code = 'APWOF039100001';
    raise exception 'FAIL 9: registry row changed';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from private.student_id_registry where student_code = 'APWOF039100001';
    raise exception 'FAIL 9: registry row deleted';
  exception when insufficient_privilege then null;
  end;
  begin
    truncate private.student_id_registry;
    raise exception 'FAIL 9: registry truncated';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 10: 300 registrations in one go (2093) → 300 distinct, gap-free IDs 001…300
-- ---------------------------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8020-' || lpad(g::text, 12, '0'))::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'idtest-bulk-' || g || '@example.test', '{"full_name":"Bulk"}'::jsonb, now(), now()
  from generate_series(1, 300) g;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study,
  graduation_year, agreed_to_code_of_conduct, registration_source, learning_mode, created_at, updated_at)
select ('00000000-0000-4000-8020-' || lpad(g::text, 12, '0'))::uuid, '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 2027,
       true, 'completion', 'offline', '2093-01-10 10:00:00+05:30', '2093-01-10 10:00:00+05:30'
  from generate_series(1, 300) g;
do $$
begin
  if (select count(distinct student_code) from public.student_registrations where student_code like 'APWOF0193%') <> 300
     or (select min(student_code) from public.student_registrations where student_code like 'APWOF0193%') <> 'APWOF019300001'
     or (select max(student_code) from public.student_registrations where student_code like 'APWOF0193%') <> 'APWOF019300300' then
    raise exception 'FAIL 10: bulk IDs not distinct / not 001–300';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 11: a registration that fails after its number was drawn never frees that number
-- ---------------------------------------------------------------------------
do $$
declare v text; drawn bigint;
begin
  drawn := pg_temp.last_value('private.student_id_seq_v3_of_2091');       -- 15 so far
  begin
    -- graduation_year 1900 violates a CHECK evaluated after the BEFORE INSERT trigger drew a number
    insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study,
      graduation_year, agreed_to_code_of_conduct, registration_source, learning_mode, created_at, updated_at)
    values (pg_temp.uid(28), '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 1900, true, 'completion', 'offline',
            '2091-09-01 09:00:00+05:30', '2091-09-01 09:00:00+05:30');
    raise exception 'FAIL 11: the invalid registration was accepted';
  exception when check_violation then null;
  end;
  if pg_temp.last_value('private.student_id_seq_v3_of_2091') <> drawn + 1 then
    raise exception 'FAIL 11: the failed registration did not consume a number';
  end if;
  v := pg_temp.reg(pg_temp.uid(28), '2091-09-01 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-09-01 09:00:00+05:30', (drawn + 2)::int) then
    raise exception 'FAIL 11: expected number % (the failed number % stays unused), got %', drawn + 2, drawn + 1, v;
  end if;
  if exists (select 1 from private.student_id_registry where student_code = pg_temp.code('OF', '2091-09-01 09:00:00+05:30', (drawn + 1)::int)) then
    raise exception 'FAIL 11: the failed number was recorded for someone';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 12: a new year has its own counter (2094 starts at 001, also for later numbers ≥ 1000 formatting)
-- ---------------------------------------------------------------------------
do $$
declare v text;
begin
  v := pg_temp.reg(pg_temp.uid(29), '2094-01-01 00:05:00+05:30');
  if v <> pg_temp.code('OF', '2094-01-01 00:05:00+05:30', 1) then raise exception 'FAIL 12: first 2094 student got %', v; end if;
  -- the IST date decides the year: 31 Dec 2094 20:00 UTC is 1 Jan 2095 in India
  v := pg_temp.reg(pg_temp.uid(31), '2094-12-31 20:00:00+00');
  if v <> 'APWOF019500001' then raise exception 'FAIL 12: IST year not used (%)', v; end if;
  -- six-digit numbers are not truncated
  perform setval('private.student_id_seq_v3_of_2094', 99999);
  v := pg_temp.reg(pg_temp.uid(32), '2094-02-01 09:00:00+05:30');
  if v <> 'APWOF0294100000' then raise exception 'FAIL 12: number 100000 formatted as %', v; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 13: Online stays closed
-- ---------------------------------------------------------------------------
do $$
declare before_on bigint;
begin
  before_on := pg_temp.last_value('private.student_id_seq_v3_on_2026');
  begin
    perform pg_temp.reg(pg_temp.uid(33), now(), 'online');
    raise exception 'FAIL 13: an Online registration row was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like 'student_id_online_closed:%' then raise exception 'FAIL 13: wrong error %', sqlerrm; end if;
  end;
  begin
    perform private.apply_registration(pg_temp.uid(33),
      '{"full_name":"Online","mobile":"9000000033","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"online","agreed_to_code_of_conduct":true,"college_id_number":"ON-33"}',
      'completion');
    raise exception 'FAIL 13: Online registration accepted';
  exception when invalid_parameter_value then
    if sqlerrm not like 'invalid_registration:learning_mode%' then raise exception 'FAIL 13: wrong error %', sqlerrm; end if;
  end;
  if pg_temp.last_value('private.student_id_seq_v3_on_2026') <> before_on then
    raise exception 'FAIL 13: a refused Online registration consumed an Online number';
  end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'public.lesson_progress'::regclass and tgname = 'lesson_progress_online_locked' and tgenabled = 'O')
     or not exists (select 1 from pg_trigger where tgrelid = 'public.profiles'::regclass and tgname = 'profiles_learning_mode_guard' and tgenabled = 'O') then
    raise exception 'FAIL 13: an Online lock trigger is missing';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 14: historical IDs are unchanged and recorded (legacy)
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from id_before b join public.student_registrations s on s.user_id = b.user_id where s.student_code <> b.student_code) then
    raise exception 'FAIL 14: a historical ID changed';
  end if;
  if exists (select 1 from id_before b where b.student_code ~ '^APW[0-9]{7}$'
              and not exists (select 1 from private.student_id_registry r
                               where r.student_code = b.student_code and r.user_id = b.user_id and r.scheme = 'legacy')) then
    raise exception 'FAIL 14: a historical ID is not recorded as legacy';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 16: fresh start (owner only) — refused while students are registered; once none are, the IDs of
--     deleted accounts are released and every counter starts again at 001 (existing accounts keep theirs)
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);   -- back to the owner (SQL Editor), as in real use
do $$
declare r jsonb; v text;
begin
  begin
    perform private.student_id_fresh_start();
    raise exception 'FAIL 16: fresh start ran while students are registered';
  exception when object_not_in_prerequisite_state then null;
  end;
  delete from public.student_registrations;            -- every student removed (rolled back at the end)
  r := private.student_id_fresh_start();
  if (r ->> 'counters_reset')::int < 20 or (r ->> 'released_ids')::int < 1 then raise exception 'FAIL 16: summary %', r; end if;
  if exists (select 1 from private.student_id_registry x where not exists (select 1 from auth.users u where u.id = x.user_id)) then
    raise exception 'FAIL 16: IDs of deleted accounts were not released';
  end if;
  if not exists (select 1 from private.student_id_registry where student_code = pg_temp.code('OF', '2091-03-01 10:00:00+05:30', 1) and user_id = pg_temp.uid(1)) then
    raise exception 'FAIL 16: an existing account lost its ID';
  end if;
  if exists (select 1 from pg_trigger where tgrelid = 'private.student_id_registry'::regclass and tgname = 'student_id_registry_no_change' and tgenabled <> 'O') then
    raise exception 'FAIL 16: the registry guard was left disabled';
  end if;
  -- 2091 starts again at 001; 001–007 still belong to existing accounts, 008 was released (account deleted)
  v := pg_temp.reg(pg_temp.uid(35), '2091-10-01 09:00:00+05:30');
  if v <> pg_temp.code('OF', '2091-10-01 09:00:00+05:30', 8) then raise exception 'FAIL 16: expected the first free number 00008, got %', v; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 15: the real registration path after the fresh start: the first student of the year gets …001; the
--     "already registered" path returns the same ID and consumes nothing. (The counter restart above is
--     transactional, so these numbers are rolled back with the test — real counters are not touched.)
-- ---------------------------------------------------------------------------
do $$
declare r text; v text; v2 text; n_before bigint; yy text := to_char(now() at time zone 'Asia/Kolkata', 'YY');
        seq text := 'private.student_id_seq_v3_of_' || to_char(now() at time zone 'Asia/Kolkata', 'YYYY');
begin
  r := private.apply_registration(pg_temp.uid(34),
    '{"full_name":"Real path","mobile":"9000000034","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RP-34","student_code":"APWOF26999"}',
    'completion');
  select student_code into v from public.student_registrations where user_id = pg_temp.uid(34);
  if r <> 'saved' or v <> pg_temp.code('OF', now(), 1) then raise exception 'FAIL 15: first student after a fresh start got % / % (expected %)', r, v, pg_temp.code('OF', now(), 1); end if;
  n_before := pg_temp.last_value(seq);
  r := private.apply_registration(pg_temp.uid(34),
    '{"full_name":"Real path","mobile":"9000000034","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RP-34"}',
    'completion');
  select student_code into v2 from public.student_registrations where user_id = pg_temp.uid(34);
  if r <> 'already_registered' or v2 <> v or pg_temp.last_value(seq) <> n_before then
    raise exception 'FAIL 15: "already registered" changed the ID or consumed a number (% → %)', v, v2;
  end if;
  r := private.apply_registration(pg_temp.uid(36),
    '{"full_name":"Real path 2","mobile":"9000000036","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RP-36"}',
    'completion');
  if (select student_code from public.student_registrations where user_id = pg_temp.uid(36)) <> pg_temp.code('OF', now(), 2) then
    raise exception 'FAIL 15: second student did not get …002';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 17: automatic restart (20261130002200)
-- ---------------------------------------------------------------------------
do $$
declare v text;
begin
  -- (a) one student left → numbering continues: students …00001 (uid 34) and …00002 (uid 36) exist this year;
  --     uid 36's account is deleted → the next student gets …00003, and uid 34 keeps …00001
  delete from auth.users where id = pg_temp.uid(36);
  perform private.apply_registration(pg_temp.uid(37),
    '{"full_name":"Restart A","mobile":"9000000037","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RS-37"}',
    'completion');
  select student_code into v from public.student_registrations where user_id = pg_temp.uid(37);
  if v <> pg_temp.code('OF', now(), 3) then
    raise exception 'FAIL 17: with a student left, numbering must continue (expected %), got %', pg_temp.code('OF', now(), 3), v;
  end if;
  if (select student_code from public.student_registrations where user_id = pg_temp.uid(34)) <> pg_temp.code('OF', now(), 1) then
    raise exception 'FAIL 17: the remaining student''s ID changed';
  end if;

  -- (b) every student account deleted → the next registration starts again at …00001, automatically
  delete from auth.users u where exists (select 1 from public.student_registrations s where s.user_id = u.id);
  if exists (select 1 from public.student_registrations) then raise exception 'FAIL 17: setup — students left'; end if;
  perform private.apply_registration(pg_temp.uid(38),
    '{"full_name":"Restart B","mobile":"9000000038","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RS-38"}',
    'completion');
  select student_code into v from public.student_registrations where user_id = pg_temp.uid(38);
  if v <> pg_temp.code('OF', now(), 1) then
    raise exception 'FAIL 17: after every student was removed, the next ID must be % — got %', pg_temp.code('OF', now(), 1), v;
  end if;
  if exists (select 1 from private.student_id_registry x where not exists (select 1 from auth.users u where u.id = x.user_id)) then
    raise exception 'FAIL 17: IDs of deleted accounts were not released by the automatic restart';
  end if;
  if exists (select 1 from pg_trigger where tgrelid = 'private.student_id_registry'::regclass and tgname = 'student_id_registry_no_change' and tgenabled <> 'O') then
    raise exception 'FAIL 17: the registry guard was left disabled';
  end if;
  -- (c) and from there it continues: the next student gets …00002
  perform private.apply_registration(pg_temp.uid(39),
    '{"full_name":"Restart C","mobile":"9000000039","date_of_birth":"2003-03-03","city":"Pune","college":"COEP","degree":"BCA","branch":"Apps","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"RS-39"}',
    'completion');
  if (select student_code from public.student_registrations where user_id = pg_temp.uid(39)) <> pg_temp.code('OF', now(), 2) then
    raise exception 'FAIL 17: the student after the restart did not get …00002';
  end if;
end $$;

do $$ begin raise notice 'ALL STUDENT ID REGISTRY CHECKS PASSED'; end $$;

rollback;
