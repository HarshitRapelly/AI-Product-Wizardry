-- =============================================================================
-- 20261219006800 checks — class attendance synced from the Google Sheet
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the Data API, then ROLLS BACK.
-- Nothing is persisted. Finishing with the notice "ALL ATTENDANCE CHECKS PASSED" means every check passed.
-- (Registering test students uses Student IDs; on staging run student_id_counter_restore_staging_only.sql after.)
--
-- Rules checked:
--   - a sync saves Present / Absent for offline students matched by college roll number (case and spaces ignored);
--   - columns in the future, columns with nobody Present (pre-filled "Absent") and invalid dates are skipped and
--     reported; empty cells are not recorded;
--   - roll numbers that match nobody, an online student, more than one student, or appear twice in the sheet are
--     reported and not used;
--   - a re-sync corrects a changed mark and counts it; unchanged marks are not rewritten;
--   - only service_role can sync; a student reads only their own marks; only admins read everyone's.
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);

-- A, B: offline · C: online · D1, D2: offline with the same roll number · E: offline, not in the sheet · Z: admin
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8068-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'att-check-' || n || '@example.test', jsonb_build_object('full_name', 'ATT ' || n), now(), now()
  from unnest(array['a1', 'b1', 'c1', 'd1', 'd2', 'e1', 'f1']) as n;
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8068-0000000000f1', 'attendance checks');

do $$
declare u record;
begin
  for u in select * from (values ('a1', '9000006801', 'T99H01A0001'), ('b1', '9000006802', 't99h01a0002'),
                                 ('c1', '9000006803', 'T99H01A0003'), ('d1', '9000006804', 'T99H01A0004'),
                                 ('d2', '9000006805', 'T99H01A0004'), ('e1', '9000006806', 'T99H01A0006')) t(n, mobile, roll) loop
    perform private.apply_registration(('00000000-0000-4000-8068-0000000000' || u.n)::uuid,
      jsonb_build_object('full_name', 'ATT ' || u.n, 'mobile', u.mobile, 'date_of_birth', '2004-04-04', 'city', 'Pune', 'college', 'Test College',
        'degree', 'B.E.', 'branch', 'CSE', 'year_of_study', '3rd year', 'graduation_year', 2027, 'learning_mode', 'offline',
        'college_id_number', u.roll, 'agreed_to_code_of_conduct', true),
      'email_signup');
  end loop;
  update public.student_registrations set learning_mode = 'online' where user_id = '00000000-0000-4000-8068-0000000000c1';
  if (select count(*) from public.student_registrations where user_id::text like '00000000-0000-4000-8068-%') <> 6 then
    raise exception 'FAIL: test setup — registrations';
  end if;
end $$;

-- ===========================================================================
-- A. Sync (as the service role would): rules and report
-- ===========================================================================
do $$
declare r jsonb; v_future text := to_char((now() at time zone 'Asia/Kolkata')::date + 5, 'YYYY-MM-DD');
begin
  delete from private.class_attendance where class_date in ('2026-11-30', '2026-12-04', '2026-12-08');
  delete from private.attendance_classes where class_date in ('2026-11-30', '2026-12-04', '2026-12-08');

  r := public.attendance_sync(jsonb_build_object('trigger', 'test',
    'classes', jsonb_build_array(
       jsonb_build_object('date', '2026-11-30', 'code', 'M1_T1_ST1&2'),
       jsonb_build_object('date', '2026-12-04', 'code', 'M1_T1_ST3&4'),     -- everyone Absent: not taken yet
       jsonb_build_object('date', '2026-12-08', 'code', 'M1_T2_ST1&2'),
       jsonb_build_object('date', v_future, 'code', 'LATER'),               -- future
       jsonb_build_object('date', '2026-02-30', 'code', 'BAD')),            -- not a date
    'rows', jsonb_build_array(
       jsonb_build_object('roll', ' t99h01 a0001 ', 'marks', jsonb_build_object('2026-11-30', 'Present', '2026-12-04', 'Absent', '2026-12-08', 'Absent', v_future, 'Present')),
       jsonb_build_object('roll', 'T99H01A0002', 'marks', jsonb_build_object('2026-11-30', 'absent', '2026-12-04', 'Absent', '2026-12-08', '')),
       jsonb_build_object('roll', 'T99H01A0003', 'marks', jsonb_build_object('2026-11-30', 'Present')),        -- online student
       jsonb_build_object('roll', 'T99H01A0004', 'marks', jsonb_build_object('2026-11-30', 'Present')),        -- two students
       jsonb_build_object('roll', 'ZZ99NOBODY', 'marks', jsonb_build_object('2026-11-30', 'Present')),         -- nobody
       jsonb_build_object('roll', '', 'marks', jsonb_build_object('2026-11-30', 'Present')),                   -- blank row
       jsonb_build_object('roll', 'X', 'marks', jsonb_build_object('2026-12-08', 'Present')))));               -- makes 12-08 taken

  if r -> 'classes_used' <> '["2026-11-30", "2026-12-08"]'::jsonb then raise exception 'FAIL: classes used %', r -> 'classes_used'; end if;
  if r -> 'classes_skipped_not_taken' <> '["2026-12-04"]'::jsonb then raise exception 'FAIL: not-taken %', r; end if;
  if r -> 'classes_skipped_future' <> jsonb_build_array(v_future) then raise exception 'FAIL: future %', r; end if;
  if r -> 'classes_bad_date' <> '["2026-02-30"]'::jsonb then raise exception 'FAIL: bad date %', r; end if;
  if (r ->> 'students_matched')::int <> 2 then raise exception 'FAIL: matched %', r; end if;
  if not (r -> 'rolls_not_found') @> '["T99H01A0003", "ZZ99NOBODY", "X"]'::jsonb or jsonb_array_length(r -> 'rolls_not_found') <> 3 then
    raise exception 'FAIL: not found %', r -> 'rolls_not_found';
  end if;
  if r -> 'rolls_ambiguous' <> '["T99H01A0004"]'::jsonb then raise exception 'FAIL: ambiguous %', r; end if;
  if r -> 'rolls_duplicated_in_sheet' <> '[]'::jsonb then raise exception 'FAIL: duplicated %', r; end if;
  -- A: 11-30 Present, 12-08 Absent (2 marks) · B: 11-30 Absent, 12-08 empty → not recorded (1 mark)
  if (r ->> 'marks_saved')::int <> 3 or (r ->> 'marks_new_or_changed')::int <> 3 then raise exception 'FAIL: marks %', r; end if;
  if (select string_agg(right(user_id::text, 2) || ':' || class_date || '=' || present, ' ' order by user_id, class_date)
        from private.class_attendance where user_id::text like '00000000-0000-4000-8068-%')
     is distinct from 'a1:2026-11-30=true a1:2026-12-08=false b1:2026-11-30=false' then
    raise exception 'FAIL: stored marks wrong';
  end if;
  if (select session_code from private.attendance_classes where class_date = '2026-11-30') <> 'M1_T1_ST1&2'
     or exists (select 1 from private.attendance_classes where class_date in ('2026-12-04', '2026-02-28')) then
    raise exception 'FAIL: classes stored wrong';
  end if;
  if (select trigger_kind || '/' || classes_used || '/' || marks_saved from private.attendance_syncs order by id desc limit 1) <> 'test/2/3' then
    raise exception 'FAIL: sync not logged';
  end if;

  -- Re-sync: A's 11-30 corrected to Absent, B's 12-08 now Present; the rest unchanged → 3 new or changed
  r := public.attendance_sync(jsonb_build_object('trigger', 'nightly',
    'classes', jsonb_build_array(jsonb_build_object('date', '2026-11-30', 'code', 'M1_T1_ST1&2 (corrected)'),
                                 jsonb_build_object('date', '2026-12-08', 'code', 'M1_T2_ST1&2')),
    'rows', jsonb_build_array(
       jsonb_build_object('roll', 'T99H01A0001', 'marks', jsonb_build_object('2026-11-30', 'Absent', '2026-12-08', 'Absent')),
       jsonb_build_object('roll', 'T99H01A0002', 'marks', jsonb_build_object('2026-11-30', 'Present', '2026-12-08', 'Present')))));
  if (r ->> 'marks_saved')::int <> 4 or (r ->> 'marks_new_or_changed')::int <> 3 then raise exception 'FAIL: re-sync %', r; end if;
  if (select string_agg(right(user_id::text, 2) || ':' || class_date || '=' || present, ' ' order by user_id, class_date)
        from private.class_attendance where user_id::text like '00000000-0000-4000-8068-%')
     is distinct from 'a1:2026-11-30=false a1:2026-12-08=false b1:2026-11-30=true b1:2026-12-08=true' then
    raise exception 'FAIL: re-sync marks wrong';
  end if;
  if (select session_code from private.attendance_classes where class_date = '2026-11-30') <> 'M1_T1_ST1&2 (corrected)' then
    raise exception 'FAIL: session code not updated';
  end if;

  -- A roll number twice in the sheet: reported, neither row used
  r := public.attendance_sync(jsonb_build_object('trigger', 'test',
    'classes', jsonb_build_array(jsonb_build_object('date', '2026-11-30', 'code', 'M1_T1_ST1&2')),
    'rows', jsonb_build_array(
       jsonb_build_object('roll', 'T99H01A0001', 'marks', jsonb_build_object('2026-11-30', 'Present')),
       jsonb_build_object('roll', 'T99H01A0001', 'marks', jsonb_build_object('2026-11-30', 'Present')))));
  if r -> 'rolls_duplicated_in_sheet' <> '["T99H01A0001"]'::jsonb or (r ->> 'marks_saved')::int <> 0
     or (select present from private.class_attendance where user_id = '00000000-0000-4000-8068-0000000000a1' and class_date = '2026-11-30') then
    raise exception 'FAIL: duplicate roll handling %', r;
  end if;

  -- Bad payloads are refused
  begin
    perform public.attendance_sync('{"classes": 1, "rows": []}'::jsonb);
    raise exception 'FAIL: bad payload accepted';
  exception when invalid_parameter_value then null; end;
end $$;

-- ===========================================================================
-- B. A student: own marks only; cannot sync, cannot read everyone's
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8068-0000000000a1","role":"authenticated"}', true);
do $$
begin
  if (select string_agg(class_date || '=' || present, ' ' order by class_date) from public.my_attendance())
     is distinct from '2026-11-30=false 2026-12-08=false' then
    raise exception 'FAIL: A''s own attendance wrong';
  end if;
  begin
    perform public.attendance_sync('{"classes": [], "rows": []}'::jsonb);
    raise exception 'FAIL: a student could sync';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_attendance();
    raise exception 'FAIL: a student read everyone''s attendance';
  exception when insufficient_privilege then null; end;
  begin
    perform 1 from private.class_attendance limit 1;
    raise exception 'FAIL: a student read the attendance table';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8068-0000000000e1","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from public.my_attendance()) then raise exception 'FAIL: E sees marks that are not theirs'; end if;
end $$;
reset role;

-- ===========================================================================
-- C. An admin: everyone's marks
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8068-0000000000f1","role":"authenticated"}', true);
do $$
declare j jsonb;
begin
  j := public.admin_attendance();
  if not exists (select 1 from jsonb_array_elements(j -> 'students') s
                  where s ->> 'user_id' = '00000000-0000-4000-8068-0000000000b1' and s -> 'marks' = '{"2026-11-30": true, "2026-12-08": true}'::jsonb
                    and s ->> 'roll' = 't99h01a0002')
     or exists (select 1 from jsonb_array_elements(j -> 'students') s
                 where s ->> 'user_id' in ('00000000-0000-4000-8068-0000000000c1', '00000000-0000-4000-8068-0000000000f1'))
     or not exists (select 1 from jsonb_array_elements(j -> 'students') s
                     where s ->> 'user_id' = '00000000-0000-4000-8068-0000000000e1' and s -> 'marks' = '{}'::jsonb)
     or not (j -> 'classes') @> '[{"date": "2026-11-30"}, {"date": "2026-12-08"}]'::jsonb
     or jsonb_array_length(j -> 'syncs') < 1 then
    raise exception 'FAIL: admin view wrong';
  end if;
  raise notice 'ALL ATTENDANCE CHECKS PASSED';
end $$;
reset role;

rollback;
