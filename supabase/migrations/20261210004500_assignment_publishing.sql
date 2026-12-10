-- =============================================================================
-- 20261210004500 — Assignments: publishing is a separate, explicit admin action (draft mode)
-- =============================================================================
-- Run AFTER 20261210004400. Single transaction; re-runnable.
--
-- WHY (decided 10 Dec 2026): Module 1 must reach production HIDDEN. Admins inspect and test it (student view), and
-- students see it only after an admin publishes it — a step separate from deployment.
--
-- WHAT IT ADDS
--   public.admin_set_assignment_status(assignment, 'draft' | 'published', note)   admins only, audit-logged
--     publish  refused unless the marking scheme, all three sample answers (weak, medium, strong) and a deadline exist
--     hide     refused once any student has submitted (their submission would disappear from their page)
--   One-time switch to draft: every published assignment that has no submission and has never been published or
--   hidden through admin_set_assignment_status becomes a draft. Re-running this migration later never hides an
--   assignment an admin has published (the audit log records that decision).
--
-- WHAT A DRAFT MEANS (unchanged rules of 20261210004100, private.assignment_state_for): students do not see it in
--   public.my_assignments(), cannot upload (storage rule), cannot have a file checked (assignment_check_context) and
--   cannot submit. Admins see it in student view, can upload and check, and never submit.
--
-- NOT CHANGED: eligibility (Offline registration, module open), deadlines, marks, samples, submissions, policies.
--
-- ROLLBACK: supabase/rollback/20261210004500_assignment_publishing.down.sql
-- VERIFY:   supabase/tests/20261210004500_assignment_publishing_readonly_verification.sql
-- TESTS:    supabase/tests/assignment_submission_checks.sql (section H)
-- =============================================================================

begin;

do $$
begin
  if to_regclass('private.assignments') is null or to_regprocedure('private.assignment_base_due(text)') is null then
    raise exception '20261210004100 (assignments core) must be applied first';
  end if;
end $$;

create or replace function public.admin_set_assignment_status(p_assignment text, p_status text, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin  uuid := private.require_admin();
  v_note   text := nullif(btrim(coalesce(p_note, '')), '');
  a        private.assignments%rowtype;
  v_levels integer;
begin
  if p_status is null or p_status not in ('draft', 'published') then
    raise exception 'invalid_status: choose draft or published' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'invalid_request: the note is too long' using errcode = '22023';
  end if;
  select * into a from private.assignments where id = p_assignment for update;
  if not found then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  if a.status = p_status then
    return jsonb_build_object('status', a.status, 'changed', false);
  end if;

  if p_status = 'published' then
    select count(*) into v_levels from private.assignment_rubric_levels r where r.assignment_id = a.id;
    if v_levels = 0
       or (select count(*) from private.assignment_samples x
            where x.assignment_id = a.id and x.level in ('weak', 'medium', 'strong')) <> 3 then
      raise exception 'incomplete: load the marking scheme and all three sample answers before publishing' using errcode = '22023';
    end if;
    if private.assignment_base_due(a.id) is null then
      raise exception 'no_deadline: set the assignment due date in the Calendar before publishing' using errcode = '22023';
    end if;
  else
    if exists (select 1 from private.submitted_assignments s where s.assignment_id = a.id) then
      raise exception 'has_submissions: students have already submitted, so it cannot be hidden' using errcode = '22023';
    end if;
  end if;

  update private.assignments set status = p_status, updated_at = now() where id = a.id;
  perform private.audit(v_admin, 'assignment_status', null, jsonb_build_object(
    'assignment_id', a.id, 'title', a.title, 'module_number', a.module_id - 1,
    'before', a.status, 'after', p_status, 'note', v_note));
  return jsonb_build_object('status', p_status, 'changed', true);
end;
$$;
comment on function public.admin_set_assignment_status(text, text, text) is
  'Admins: publish an assignment to students or hide it again (draft). Publishing needs the marking scheme, the three sample answers and a deadline; hiding is refused once anyone has submitted. Audit-logged as assignment_status.';
revoke all on function public.admin_set_assignment_status(text, text, text) from public, anon, authenticated;
grant execute on function public.admin_set_assignment_status(text, text, text) to authenticated;

-- One-time: deploy hidden. Never undoes an admin's decision (audit log) and never hides an assignment with submissions.
update private.assignments a
   set status = 'draft', updated_at = now()
 where a.status = 'published'
   and not exists (select 1 from private.submitted_assignments s where s.assignment_id = a.id)
   and not exists (select 1 from private.admin_audit_log l
                    where l.action = 'assignment_status' and l.details ->> 'assignment_id' = a.id);

do $$
begin
  if to_regprocedure('public.admin_set_assignment_status(text,text,text)') is null
     or has_function_privilege('anon', 'public.admin_set_assignment_status(text,text,text)', 'execute') then
    raise exception 'admin_set_assignment_status missing or exposed';
  end if;
end $$;

commit;
