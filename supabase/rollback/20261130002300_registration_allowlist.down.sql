-- =============================================================================
-- ROLLBACK of 20261130002300 — registration open to every email again
-- =============================================================================
-- Restores the registration step of 20261121000200 (copied verbatim: no allowed-list check) and removes the
-- register-page and admin functions. The tables private.registration_allowlist and
-- private.registration_applications are KEPT with their rows (data is not thrown away); drop them by hand
-- only when they are no longer needed.
-- =============================================================================

begin;

create or replace function private.apply_registration(p_user_id uuid, p_reg jsonb, p_source text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  n jsonb := private.normalize_registration(p_reg); -- raises if invalid
begin
  if p_source not in ('email_signup', 'completion') then
    raise exception 'invalid_registration:source' using errcode = '22023';
  end if;

  perform private.create_profile_for_user(p_user_id); -- make sure the profile exists

  insert into public.student_registrations (
    user_id, date_of_birth, city, college, degree, degree_other, branch,
    year_of_study, graduation_year, aspiration, preferred_slot, main_device,
    agreed_to_code_of_conduct, schedule_updates_opt_in, registration_source,
    mobile_number, learning_mode, college_id_number)
  values (
    p_user_id, (n ->> 'date_of_birth')::date, n ->> 'city', n ->> 'college', n ->> 'degree',
    n ->> 'degree_other', n ->> 'branch', n ->> 'year_of_study', (n ->> 'graduation_year')::smallint,
    n ->> 'aspiration', n ->> 'preferred_slot', n ->> 'main_device',
    true, (n ->> 'schedule_updates_opt_in')::boolean, p_source,
    n ->> 'mobile', n ->> 'learning_mode', n ->> 'college_id_number')
  on conflict (user_id) do nothing;

  if not found then
    return 'already_registered'; -- existing registration left exactly as it was
  end if;

  -- Only fill profile fields that are still empty; existing values are kept.
  update public.profiles
     set full_name     = coalesce(nullif(btrim(full_name), ''), n ->> 'full_name'),
         phone         = coalesce(nullif(btrim(phone), ''), n ->> 'mobile'),
         learning_mode = coalesce(learning_mode, n ->> 'learning_mode')
   where id = p_user_id;

  return 'saved';
end;
$$;

revoke all on function private.apply_registration(uuid, jsonb, text) from public, anon, authenticated;

drop function if exists public.registration_email_allowed(text);
drop function if exists public.submit_registration_application(text, jsonb);
drop function if exists public.admin_list_registration_applications();
drop function if exists public.admin_get_registration_application(bigint);
drop function if exists public.admin_decide_registration_application(bigint, text, text);
drop function if exists private.registration_allowed(text);

do $$
begin
  if pg_get_functiondef('private.apply_registration(uuid, jsonb, text)'::regprocedure) like '%registration_not_allowed%' then
    raise exception 'rollback self-check: the registration step still checks the list';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
