-- Checks for 20261219006700 (scheduled assignment-deadline emails). Run on STAGING only:
--   npx supabase db query --linked --yes -f supabase/tests/assignment_announcement_checks.sql
-- Everything happens inside one transaction that is rolled back; no email is sent (the scheduler's Vault secrets are
-- not used and the Edge Function is not called).
begin;

do $$
declare
  v_key   text;
  v_count integer;
  v_due   timestamptz;
begin
  -- A. Schedule rows
  if (select count(*) from private.email_announcements
       where key in ('m1-deadline-2026-12-19', 'm1-deadline-2026-12-20', 'm1-deadline-2026-12-21')
         and assignment_id = 'm1-assignment') <> 3 then
    raise exception 'A: three Module 1 rows expected';
  end if;
  if (select string_agg(to_char(send_at at time zone 'Asia/Kolkata', 'DD HH24:MI'), ' ' order by send_at)
        from private.email_announcements where key like 'm1-deadline-2026-12-%') <> '19 18:00 20 10:00 21 10:00' then
    raise exception 'A: send times wrong';
  end if;

  -- B. Students cannot call anything
  if has_function_privilege('authenticated', 'public.announcement_claim_due()', 'execute')
     or has_function_privilege('authenticated', 'public.announcement_recipients()', 'execute')
     or has_function_privilege('anon', 'public.announcement_info(text)', 'execute') then
    raise exception 'B: grants too wide';
  end if;

  -- C. Claiming: pretend the real rows are already done, then add a due row, a 5-hours-late row and a future row.
  update private.email_announcements set claimed_at = now(), sent_at = now() where key like 'm1-deadline-2026-12-%';
  insert into private.email_announcements (key, assignment_id, send_at) values
    ('test-due', 'm1-assignment', now() - interval '1 minute'),
    ('test-late', 'm1-assignment', now() - interval '5 hours'),
    ('test-future', 'm1-assignment', now() + interval '1 hour');
end $$;

set local role service_role;

do $$
declare
  r record;
  n integer := 0;
begin
  for r in select * from public.announcement_claim_due() loop
    n := n + 1;
    if r.key <> 'test-due' or r.module_number <> 1 or r.due_at is null or r.title is null then
      raise exception 'C: wrong claim % % %', r.key, r.module_number, r.due_at;
    end if;
  end loop;
  if n <> 1 then raise exception 'C: expected one claim, got %', n; end if;
  if exists (select 1 from public.announcement_claim_due()) then
    raise exception 'C: second claim must return nothing (late and future rows are not due)';
  end if;
  perform public.announcement_finish('test-due', 10, 10, 0);
  if (select count(*) from public.announcement_info('m1-deadline-2026-12-19')) <> 1 then
    raise exception 'D: announcement_info';
  end if;
  if (select count(*) from public.announcement_recipients()) < 1 then
    raise exception 'D: no recipients';
  end if;
  raise notice 'recipients (registered students): %', (select count(*) from public.announcement_recipients());
end $$;

reset role;

do $$
begin
  if (select sent from private.email_announcements where key = 'test-due') <> 10
     or (select sent_at from private.email_announcements where key = 'test-due') is null then
    raise exception 'E: finish not recorded';
  end if;
  if (select claimed_at from private.email_announcements where key = 'test-late') is not null then
    raise exception 'E: late row must stay unclaimed';
  end if;
  raise notice 'ALL ASSIGNMENT ANNOUNCEMENT CHECKS PASSED';
end $$;

rollback;
