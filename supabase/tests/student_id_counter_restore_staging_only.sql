-- =============================================================================
-- STAGING ONLY — never run on production.
-- Database test suites that register students (apply_registration) draw real numbers from the student ID
-- counters, and sequences never roll back, so a test run leaves gaps on staging (the next real student would
-- skip numbers). Run this after the suites: every counter goes back to the highest number actually recorded
-- in private.student_id_registry for its format, mode and year (or to the start if none). No duplicate is
-- possible: the allocator skips every recorded ID.
-- On production this would let numbers drawn by failed registrations be issued again, which the
-- permanent-ID rules forbid — hence staging only.
--   student_id_seq_v3_<of|on>_<yyyy>  → APWOF112600001 format (20261130002100)
--   student_id_seq_<of|on>_<yyyy>     → APWOF26001 format (20261130001900)
-- =============================================================================
do $$
declare
  s record; m text[]; v_max integer; n integer := 0;
begin
  for s in
    select c.relname from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
     where ns.nspname = 'private' and c.relkind = 'S' and c.relname ~ '^student_id_seq_(v3_)?(of|on)_[0-9]{4}$'
  loop
    m := regexp_match(s.relname, '^student_id_seq_(v3_)?(of|on)_([0-9]{4})$');
    select max(id_seq) into v_max from private.student_id_registry
     where scheme = case when m[1] is null then 'apw_mode_year' else 'apw_mode_month_year' end
       and learning_mode = case m[2] when 'of' then 'offline' else 'online' end
       and id_year = m[3]::integer;
    if v_max is null then
      perform setval(format('private.%I', s.relname), 1, false);
    else
      perform setval(format('private.%I', s.relname), v_max, true);
    end if;
    n := n + 1;
  end loop;
  raise notice 'student ID counters restored: %', n;
end $$;
