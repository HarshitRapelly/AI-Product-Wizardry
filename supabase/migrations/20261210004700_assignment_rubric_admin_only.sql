-- =============================================================================
-- 20261210004700 — Assignments: the marking scheme is no longer shown to students
-- =============================================================================
-- Run AFTER 20261210004600. Single transaction; re-runnable.
--
-- WHY (decided 10 Dec 2026): students must not see the marking rubric (the mark levels and their descriptions) or
-- the evaluation note. Hiding it on the page is not enough, because public.my_assignments() sent it to the browser.
--
-- WHAT IT CHANGES (generated from the current definitions; only the marking-scheme lines differ)
--   public.my_assignments()                       no longer returns 'rubric' or 'evaluation_note' (still 'total_marks')
--   public.admin_assignment_marking_guide(text)   ADMINS ONLY: now also returns 'rubric', 'evaluation_note' and
--                                                 'total_marks', so markers see the scheme in Admin → Assignments
--   comment on private.assignment_rubric_levels   says admins only
--
-- NOT CHANGED: the marking scheme itself (5 levels, out of 4), what publishing requires (marking scheme, 3 samples,
--   deadline), samples, deadlines, uploads, submissions, policies, grants (checked below).
--
-- ROLLBACK: supabase/rollback/20261210004700_assignment_rubric_admin_only.down.sql
-- VERIFY:   supabase/tests/20261210004700_assignment_rubric_admin_only_readonly_verification.sql
-- =============================================================================

begin;

create or replace function public.my_assignments()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'You must be signed in' using errcode = '28000';
  end if;
  if not private.is_registered(v_uid) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(x.item order by x.module_id)
      from (
        select a.module_id,
               case when st.state = 'locked' then
                 jsonb_build_object('id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'state', 'locked',
                                    'due_at', private.assignment_due_for(v_uid, a.id))
               else
                 jsonb_build_object(
                   'id', a.id, 'module_number', a.module_id - 1, 'title', a.title, 'task', a.task,
                   'instructions', a.instructions, 'template', a.template, 'file_rules', a.file_rules,
                   'total_marks', a.total_marks,
                   'state', st.state,
                   'draft', a.status = 'draft',
                   'is_admin', private.is_admin(v_uid),
                   'due_at', private.assignment_due_for(v_uid, a.id),
                   'extended', exists (select 1 from private.assignment_extensions e where e.assignment_id = a.id and e.user_id = v_uid),
                   'reopened', exists (select 1 from private.submitted_assignments s
                                        where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is not null),
                   'submission', (select jsonb_build_object('submitted_at', s.submitted_at, 'status', s.status, 'upload_id', u.id,
                                                            'file_name', u.file_name, 'storage_path', u.storage_path,
                                                            'product_type', u.product_type, 'checks', u.checks)
                                    from private.submitted_assignments s
                                    join private.assignment_uploads u on u.id = s.upload_id
                                   where s.assignment_id = a.id and s.user_id = v_uid and s.reopened_at is null),
                   'latest_upload', (select jsonb_build_object('upload_id', u.id, 'file_name', u.file_name, 'storage_path', u.storage_path,
                                                               'checked_at', u.checked_at, 'product_type', u.product_type,
                                                               'blocking_ok', u.blocking_ok, 'checks', u.checks,
                                                               'pages', u.pages, 'words', u.words)
                                       from private.assignment_uploads u
                                      where u.assignment_id = a.id and u.user_id = v_uid
                                        and not exists (select 1 from private.submitted_assignments s where s.upload_id = u.id)
                                        and u.checked_at > coalesce((select max(s.reopened_at) from private.submitted_assignments s
                                                                      where s.assignment_id = a.id and s.user_id = v_uid), '-infinity'::timestamptz)
                                      order by u.checked_at desc
                                      limit 1),
                   'next_upload', (select coalesce(max((substring(o.name from 'upload-([0-9]{2})\.(pdf|docx)$'))::int), 0) + 1
                                     from storage.objects o
                                    where o.bucket_id = 'assignment-files' and o.name like v_uid::text || '/' || a.id || '/%'),
                   'max_uploads', 30)
               end as item
          from private.assignments a
          cross join lateral (select private.assignment_state_for(v_uid, a.id) as state) st
         where st.state <> 'not_found'
      ) x), '[]'::jsonb);
end;
$$;
comment on function public.my_assignments() is
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Never includes the marking scheme (rubric levels, evaluation note), sample answers or marker notes.';
revoke all on function public.my_assignments() from public, anon, authenticated;
grant execute on function public.my_assignments() to authenticated;

create or replace function public.admin_assignment_marking_guide(p_assignment text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  if not exists (select 1 from private.assignments a where a.id = p_assignment) then
    raise exception 'unknown_assignment' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'columns', (select coalesce(jsonb_agg(c.v ->> 'label' order by c.i), '[]'::jsonb)
                  from private.assignments a
                  cross join lateral jsonb_array_elements(coalesce(a.template -> 'table' -> 'columns', '[]'::jsonb)) with ordinality c(v, i)
                 where a.id = p_assignment),
    'total_marks', (select a.total_marks from private.assignments a where a.id = p_assignment),
    'evaluation_note', (select a.evaluation_note from private.assignments a where a.id = p_assignment),
    'rubric', (select coalesce(jsonb_agg(jsonb_build_object('criterion', r.criterion, 'marks', r.marks,
                                                            'description', r.description) order by r.position), '[]'::jsonb)
                 from private.assignment_rubric_levels r where r.assignment_id = p_assignment),
    'guide', (select jsonb_build_object('how_to_read', g.how_to_read, 'level_guidance', g.level_guidance, 'notes', g.notes)
                from private.assignment_marking_guides g where g.assignment_id = p_assignment),
    'samples', (select coalesce(jsonb_agg(jsonb_build_object(
                         'level', x.level, 'expected_min', x.expected_min, 'expected_max', x.expected_max,
                         'quality_note', x.quality_note, 'alignment_note', x.alignment_note, 'answer', x.answer)
                         order by array_position(array['weak', 'medium', 'strong'], x.level)), '[]'::jsonb)
                  from private.assignment_samples x where x.assignment_id = p_assignment));
end;
$$;
comment on function public.admin_assignment_marking_guide(text) is 'ADMINS ONLY: the marking scheme (rubric levels, evaluation note), sample answers and marking guidance of one assignment.';
revoke all on function public.admin_assignment_marking_guide(text) from public, anon, authenticated;
grant execute on function public.admin_assignment_marking_guide(text) to authenticated;

comment on table private.assignment_rubric_levels is 'The marking scheme of each assignment. Admins only (public.admin_assignment_marking_guide); not sent to students since 20261210004700.';

do $$
begin
  if pg_get_functiondef('public.my_assignments()'::regprocedure) like '%assignment_rubric_levels%'
     or pg_get_functiondef('public.my_assignments()'::regprocedure) like '%evaluation_note%' then
    raise exception 'my_assignments still sends the marking scheme';
  end if;
  if pg_get_functiondef('public.admin_assignment_marking_guide(text)'::regprocedure) not like '%assignment_rubric_levels%'
     or pg_get_functiondef('public.admin_assignment_marking_guide(text)'::regprocedure) not like '%require_admin%' then
    raise exception 'admin marking guide incomplete';
  end if;
  if has_function_privilege('anon', 'public.my_assignments()', 'execute')
     or has_function_privilege('anon', 'public.admin_assignment_marking_guide(text)', 'execute')
     or not has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
     or not has_function_privilege('authenticated', 'public.admin_assignment_marking_guide(text)', 'execute') then
    raise exception 'grants changed unexpectedly';
  end if;
end $$;

commit;
