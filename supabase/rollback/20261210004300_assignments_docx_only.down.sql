-- =============================================================================
-- ROLLBACK 20261210004300 — back to PDF uploads (the rules of 20261210004100)
-- =============================================================================
-- Restores the bucket's PDF type and the four functions exactly as 4100 created them. Word files already uploaded
-- stay in the bucket but no longer match the upload rules. The Edge Function must be redeployed from the PDF version
-- (git history) as well, and 20261210004400's rollback run, for PDF uploads to work again.
-- =============================================================================

begin;

update storage.buckets set allowed_mime_types = array['application/pdf'] where id = 'assignment-files';

create or replace function public.assignment_upload_allowed(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m     text[];
begin
  if v_uid is null or p_name is null then
    return false;
  end if;
  m := regexp_match(p_name, '^([0-9a-f-]{36})/([a-z0-9][a-z0-9-]{1,40})/upload-([0-9]{2})\.pdf$');
  if m is null or m[1] <> v_uid::text or m[3]::int not between 1 and 30 then
    return false;
  end if;
  return private.assignment_state_for(v_uid, m[2]) = 'open';
end;
$$;
comment on function public.assignment_upload_allowed(text) is
  'Storage rule for bucket assignment-files: the caller may add <own id>/<assignment id>/upload-NN.pdf (NN 01–30) only while that assignment is open for them.';
revoke all on function public.assignment_upload_allowed(text) from public, anon, authenticated;
grant execute on function public.assignment_upload_allowed(text) to authenticated;

create or replace function public.assignment_check_context(p_user uuid, p_assignment text, p_path text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_state text;
  a       private.assignments%rowtype;
begin
  if p_user is null or p_assignment is null or p_assignment !~ '^[a-z0-9][a-z0-9-]{1,40}$'
     or p_path is null or p_path !~ ('^' || p_user::text || '/' || p_assignment || '/upload-[0-9]{2}\.pdf$') then
    return jsonb_build_object('ok', false, 'reason', 'bad_path');
  end if;
  v_state := private.assignment_state_for(p_user, p_assignment);
  if v_state <> 'open' then
    return jsonb_build_object('ok', false, 'reason', v_state);
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'assignment-files' and o.name = p_path) then
    return jsonb_build_object('ok', false, 'reason', 'file_missing');
  end if;
  select * into a from private.assignments where id = p_assignment;
  return jsonb_build_object(
    'ok', true,
    'is_admin', private.is_admin(p_user),
    'template', a.template,
    'file_rules', a.file_rules,
    'checks', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'title', c.title,
                                                            'settings', c.settings, 'message', c.message) order by c.position)
                          from private.assignment_checks c where c.assignment_id = p_assignment), '[]'::jsonb));
end;
$$;
comment on function public.assignment_check_context(uuid, text, text) is
  'service_role (Edge Function assignment-check): may this student''s uploaded file be checked now, and the assignment''s template and checks.';
revoke all on function public.assignment_check_context(uuid, text, text) from public, anon, authenticated;
grant execute on function public.assignment_check_context(uuid, text, text) to service_role;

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
                   'total_marks', a.total_marks, 'evaluation_note', a.evaluation_note,
                   'rubric', (select coalesce(jsonb_agg(jsonb_build_object('criterion', r.criterion, 'marks', r.marks,
                                                                           'description', r.description) order by r.position), '[]'::jsonb)
                                from private.assignment_rubric_levels r where r.assignment_id = a.id),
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
                   'next_upload', (select coalesce(max((substring(o.name from 'upload-([0-9]{2})\.pdf$'))::int), 0) + 1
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
  'The caller''s assignments: published ones (admins also see drafts); locked ones show only title and deadline. Includes the deadline (extension included), the active submission, the latest checked upload and the next free upload slot. Never includes sample answers or marker notes.';
revoke all on function public.my_assignments() from public, anon, authenticated;
grant execute on function public.my_assignments() to authenticated;

create or replace function public.submit_assignment(p_upload_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := (select auth.uid());
  u       private.assignment_uploads%rowtype;
  v_state text;
  v_id    uuid;
  v_at    timestamptz;
begin
  if v_uid is null then
    raise exception 'You must be signed in' using errcode = '28000';
  end if;
  select * into u from private.assignment_uploads where id = p_upload_id and user_id = v_uid;
  if not found then
    raise exception 'unknown_upload: upload your file first' using errcode = '22023';
  end if;
  if private.is_admin(v_uid) then
    raise exception 'admins_cannot_submit: administrators can try the upload and checks but cannot submit' using errcode = '42501';
  end if;
  -- One student, one assignment at a time.
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':assignment:' || u.assignment_id, 0));
  v_state := private.assignment_state_for(v_uid, u.assignment_id);
  if v_state = 'submitted' then
    raise exception 'already_submitted: you have already submitted this assignment' using errcode = '23505';
  elsif v_state = 'closed' then
    raise exception 'deadline_passed: the deadline for this assignment has passed' using errcode = '42501';
  elsif v_state <> 'open' then
    raise exception 'assignment_unavailable: this assignment is not open for you' using errcode = '42501';
  end if;
  if not u.blocking_ok then
    raise exception 'file_not_accepted: this file could not be read as a typed PDF' using errcode = '22023';
  end if;
  if exists (select 1 from private.submitted_assignments s where s.upload_id = u.id) then
    raise exception 'already_submitted: this file was submitted before' using errcode = '23505';
  end if;
  insert into private.submitted_assignments (assignment_id, user_id, upload_id, due_at)
  values (u.assignment_id, v_uid, u.id, private.assignment_due_for(v_uid, u.assignment_id))
  returning id, submitted_at into v_id, v_at;
  return jsonb_build_object('submission_id', v_id, 'submitted_at', v_at, 'file_name', u.file_name);
end;
$$;
comment on function public.submit_assignment(uuid) is
  'The one-time submission: the caller''s own checked, readable upload, while the assignment is open for them (before their deadline, not yet submitted). Admins cannot submit.';
revoke all on function public.submit_assignment(uuid) from public, anon, authenticated;
grant execute on function public.submit_assignment(uuid) to authenticated;

commit;
