-- =============================================================================
-- 20270102008000 — guest lecture recordings: a recording link on calendar entries
-- =============================================================================
-- Run AFTER 20270102007900. Single transaction; re-runnable.
--
-- The user asked (2 Jan 2027) for a "Guest lecture recordings" tab on the students' Live sessions page: every guest
-- lecture that has taken place is listed there, with "Recording will be uploaded soon" until an admin adds the
-- recording. The user uploads recordings elsewhere (YouTube unlisted / Google Drive) and pastes the link on the
-- guest lecture in the admin Calendar.
--
--   public.cohort_events.recording_url  https link only (like meeting_url), at most 500 characters, NULL = none yet.
--   public.admin_save_event             same as in 20261124001100, plus the key recording_url (create and update;
--                                       audited as before). admin_list_events returns e.* and needs no change.
--
-- NOT CHANGED: the students' read policy (published rows of their mode; suspended students read nothing), every
-- other column, and every existing row (recording_url starts NULL everywhere).
--
-- ROLLBACK: supabase/rollback/20270102008000_event_recordings.down.sql
-- =============================================================================

begin;

alter table public.cohort_events
  add column if not exists recording_url text;

alter table public.cohort_events drop constraint if exists cohort_events_recording_url_https;
alter table public.cohort_events
  add constraint cohort_events_recording_url_https
  check (recording_url is null or (recording_url ~ '^https://[^[:space:]]+$' and char_length(recording_url) <= 500));

comment on column public.cohort_events.recording_url is
  'Recording of the session (https link set by an admin; shown to students under Guest lecture recordings). NULL = not uploaded yet.';

-- Create (p_id NULL) or update (only the keys present in p_event change).
-- Keys: title, description, category, start_at, end_at, all_day, location, meeting_url, recording_url,
--       module_number, is_published. kind and seed_key are kept; learning_mode is 'offline'
--       for new events and is not editable (Online stays closed).
create or replace function public.admin_save_event(p_id bigint, p_event jsonb)
returns public.cohort_events
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_old   public.cohort_events%rowtype;
  v_row   public.cohort_events%rowtype;
  v_key   text;
  v_allowed constant text[] := array['title', 'description', 'category', 'start_at', 'end_at', 'all_day',
                                     'location', 'meeting_url', 'recording_url', 'module_number', 'is_published'];
begin
  if p_event is null or jsonb_typeof(p_event) <> 'object' then
    raise exception 'invalid_event:payload' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(p_event) loop
    if not v_key = any (v_allowed) then
      raise exception 'invalid_event:%', v_key using errcode = '22023';
    end if;
  end loop;

  if p_id is null then
    v_row := jsonb_populate_record(null::public.cohort_events, p_event);
    if v_row.title is null or v_row.category is null or v_row.start_at is null then
      raise exception 'invalid_event:required' using errcode = '22023';
    end if;
    insert into public.cohort_events (title, description, category, start_at, end_at, all_day, location,
                                      meeting_url, recording_url, module_number, is_published, kind, learning_mode)
    values (btrim(v_row.title), nullif(btrim(coalesce(v_row.description, '')), ''), v_row.category, v_row.start_at,
            case when coalesce(v_row.all_day, false) then null else v_row.end_at end,
            coalesce(v_row.all_day, false), nullif(btrim(coalesce(v_row.location, '')), ''),
            nullif(btrim(coalesce(v_row.meeting_url, '')), ''), nullif(btrim(coalesce(v_row.recording_url, '')), ''), v_row.module_number,
            coalesce(v_row.is_published, false), 'event', 'offline')
    returning * into v_row;
    perform private.audit(v_admin, 'event_create', null, jsonb_build_object('event', to_jsonb(v_row)));
  else
    select * into v_old from public.cohort_events e where e.id = p_id for update;
    if not found then
      raise exception 'unknown_event' using errcode = '22023';
    end if;
    -- apply only the keys present (title/category/start_at cannot be cleared: NOT NULL)
    v_row := jsonb_populate_record(v_old, p_event);
    update public.cohort_events e
       set title         = btrim(v_row.title),
           description   = nullif(btrim(coalesce(v_row.description, '')), ''),
           category      = v_row.category,
           start_at      = v_row.start_at,
           end_at        = case when v_row.all_day then null else v_row.end_at end,
           all_day       = v_row.all_day,
           location      = nullif(btrim(coalesce(v_row.location, '')), ''),
           meeting_url   = nullif(btrim(coalesce(v_row.meeting_url, '')), ''),
           recording_url = nullif(btrim(coalesce(v_row.recording_url, '')), ''),
           module_number = v_row.module_number,
           is_published  = v_row.is_published
     where e.id = p_id
    returning * into v_row;
    perform private.audit(v_admin, 'event_update', null, jsonb_build_object('before', to_jsonb(v_old), 'after', to_jsonb(v_row)));
  end if;
  return v_row;
end;
$$;
revoke all on function public.admin_save_event(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.admin_save_event(bigint, jsonb) to authenticated;

do $$
begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'cohort_events' and column_name = 'recording_url') then
    raise exception 'self-check: recording_url missing';
  end if;
  if position('recording_url' in pg_get_functiondef('public.admin_save_event(bigint, jsonb)'::regprocedure)) = 0 then
    raise exception 'self-check: admin_save_event does not know recording_url';
  end if;
  if has_function_privilege('anon', 'public.admin_save_event(bigint, jsonb)', 'execute') then
    raise exception 'self-check: anon can run admin_save_event';
  end if;
end $$;

commit;
