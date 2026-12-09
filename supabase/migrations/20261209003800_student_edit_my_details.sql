-- =============================================================================
-- 20261209003800 — Students edit their own details on the Profile page
-- =============================================================================
-- Run AFTER 20261124001000 (admin access: student_suspensions). Single transaction; re-runnable.
--
-- WHY (requested 9 Dec 2026): on /profile a student could only READ their name and registration details.
--   student_registrations is read-only for the API (Migration 6), so a mistake made while registering could only be
--   fixed by an admin (admin_update_student). The Profile page also gains the details of a college profile:
--   WhatsApp number, college location, college email, semester, section, batch and LinkedIn.
--
-- WHAT IT ADDS
--   public.student_registrations, NULLABLE columns (existing rows stay valid; nothing is filled in for anyone):
--     whatsapp_same_as_mobile boolean   true = WhatsApp on the mobile number; false = whatsapp_number; null = not said
--     whatsapp_number         text      10 digits starting 6–9; set only when whatsapp_same_as_mobile is false
--     college_location        text      1–160
--     college_email           text      lower-case email, ≤ 254
--     semester                smallint  1–10
--     section                 text      1–20: letters, digits, space . / -
--     college_batch           text      1–60
--     linkedin_url            text      https://…linkedin.com/in/<name> (same rule as the cohort profile), ≤ 200
--   public.update_my_details(p_fields jsonb) → jsonb (the saved details)
--     * Acts ONLY on the signed-in caller (auth.uid()); there is no user-id parameter, so nobody can change
--       another student's details.
--     * Keys, all optional (at least one): full_name, mobile, date_of_birth, city, college, college_id_number,
--       degree, degree_other, branch, year_of_study, graduation_year, whatsapp_same_as_mobile, whatsapp_number,
--       college_location, college_email, semester, section, college_batch, linkedin_url. Any other key is refused.
--     * Same limits as the registration form and private.normalize_registration (20261121000200):
--         full_name 1–120 · mobile 10 digits starting 6–9 · date_of_birth yyyy-mm-dd, age 14–80 · city 1–80 ·
--         college 1–160 · degree from the list, degree_other (1–80) only for 'Other' · branch 1–100 ·
--         year_of_study from the list · graduation_year 2024–2031.
--       College ID Number, when sent: uppercase letters and digits only, 1–40 (the rule for NEW registrations,
--       src/lib/collegeId.ts). An older value in another format stays as it is while the student doesn't change it.
--       The new optional fields can be cleared (empty / null → NULL); the registration fields cannot.
--     * mobile is saved to student_registrations.mobile_number AND profiles.phone, so both stay the same.
--     * Fields other than full_name need a registration row (as admin_update_student).
--     * Suspended accounts are refused. Invalid input raises 22023 'invalid_details:<key>'.
--
-- WHAT IT DOES NOT CHANGE
--   No RLS policy or table grant. student_registrations stays read-only for the API.
--   Email (sign-in, see 20261209004000), Student ID, learning mode, consents, aspiration, preferred slot and device
--   cannot be changed here. profiles.full_name was already editable by its owner (Migration 1); that stays.
--   The admin audit log is not written (it records admin actions only).
--
-- ROLLBACK: supabase/rollback/20261209003800_student_edit_my_details.down.sql
-- VERIFY:   supabase/tests/20261209003800_student_edit_my_details_readonly_verification.sql
-- TESTS:    supabase/tests/my_details_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regclass('public.student_suspensions') is null or to_regclass('public.student_registrations') is null then
    raise exception '20261124001000 (admin access) and Migration 6 (student registrations) must be applied first';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'student_registrations' and column_name = 'college_id_number')
     or not exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name = 'student_registrations' and column_name = 'mobile_number') then
    raise exception 'Migrations 7 and 12 (mobile_number, college_id_number) must be applied first';
  end if;
end $$;

-- 1. New optional details ------------------------------------------------------------------------
alter table public.student_registrations
  add column if not exists whatsapp_same_as_mobile boolean,
  add column if not exists whatsapp_number         text,
  add column if not exists college_location        text,
  add column if not exists college_email           text,
  add column if not exists semester                smallint,
  add column if not exists section                 text,
  add column if not exists college_batch           text,
  add column if not exists linkedin_url            text;

do $$
declare c record;
begin
  for c in select * from (values
    ('student_registrations_whatsapp_chk',
     '(whatsapp_same_as_mobile is false) = (whatsapp_number is not null) and (whatsapp_number is null or whatsapp_number ~ ''^[6-9][0-9]{9}$'')'),
    ('student_registrations_college_location_chk',
     'college_location is null or char_length(btrim(college_location)) between 1 and 160'),
    ('student_registrations_college_email_chk',
     'college_email is null or (college_email = lower(btrim(college_email)) and char_length(college_email) <= 254 and college_email ~ ''^[^\s@]+@[^\s@]+\.[^\s@]+$'')'),
    ('student_registrations_semester_chk',
     'semester is null or semester between 1 and 10'),
    ('student_registrations_section_chk',
     'section is null or (char_length(section) between 1 and 20 and section ~ ''^[A-Za-z0-9]([A-Za-z0-9 ./-]*[A-Za-z0-9])?$'')'),
    ('student_registrations_college_batch_chk',
     'college_batch is null or char_length(btrim(college_batch)) between 1 and 60'),
    ('student_registrations_linkedin_url_chk',
     'linkedin_url is null or (char_length(linkedin_url) <= 200 and linkedin_url ~ ''^https://([a-z]{2,3}\.)?linkedin\.com/(in|pub)/[A-Za-z0-9_%-]{2,100}/?$'')')
  ) t(name, expr) loop
    if not exists (select 1 from pg_constraint where conrelid = 'public.student_registrations'::regclass and conname = c.name) then
      execute format('alter table public.student_registrations add constraint %I check (%s)', c.name, c.expr);
    end if;
  end loop;
end $$;

comment on column public.student_registrations.whatsapp_same_as_mobile is
  'Profile page: true = WhatsApp on the mobile number, false = on whatsapp_number, NULL = not answered yet.';
comment on column public.student_registrations.whatsapp_number is
  'Profile page: WhatsApp number when it differs from the mobile number (10 digits).';
comment on column public.student_registrations.college_location is 'Profile page: where the college is (optional).';
comment on column public.student_registrations.college_email is 'Profile page: the student''s college email (optional, lower case).';
comment on column public.student_registrations.semester is 'Profile page: current semester 1–10 (optional).';
comment on column public.student_registrations.section is 'Profile page: college section, e.g. IB01 (optional).';
comment on column public.student_registrations.college_batch is 'Profile page: the student''s batch at their college (optional). Not the AI Wizardry batch.';
comment on column public.student_registrations.linkedin_url is 'Profile page (career resources): LinkedIn profile link (optional).';

-- 2. The student edits their own details ---------------------------------------------------------
create or replace function public.update_my_details(p_fields jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := (select auth.uid());
  v_key      text;
  v_type     text;
  v_reg      public.student_registrations%rowtype;
  v_has_reg  boolean;
  v_name     text := btrim(p_fields ->> 'full_name');
  v_mobile   text := regexp_replace(coalesce(p_fields ->> 'mobile', ''), '[\s-]', '', 'g');
  v_dob_txt  text := btrim(p_fields ->> 'date_of_birth');
  v_dob      date;
  v_city     text := btrim(p_fields ->> 'city');
  v_coll     text := btrim(p_fields ->> 'college');
  v_cid      text := btrim(p_fields ->> 'college_id_number');
  v_degree   text;
  v_dother   text;
  v_branch   text := btrim(p_fields ->> 'branch');
  v_year     text := p_fields ->> 'year_of_study';
  v_grad     text := btrim(p_fields ->> 'graduation_year');
  v_wa_same  boolean;
  v_wa_num   text;
  v_loc      text := nullif(btrim(p_fields ->> 'college_location'), '');
  v_cmail    text := nullif(lower(btrim(p_fields ->> 'college_email')), '');
  v_sem      text := nullif(btrim(p_fields ->> 'semester'), '');
  v_section  text := nullif(btrim(p_fields ->> 'section'), '');
  v_batch    text := nullif(btrim(p_fields ->> 'college_batch'), '');
  v_linkedin text := nullif(btrim(p_fields ->> 'linkedin_url'), '');
  v_out      jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if exists (select 1 from public.student_suspensions x where x.user_id = v_uid) then
    raise exception 'account_suspended: your access is paused' using errcode = '42501';
  end if;
  if p_fields is null or jsonb_typeof(p_fields) <> 'object' or p_fields = '{}'::jsonb then
    raise exception 'invalid_details:payload' using errcode = '22023';
  end if;
  for v_key in select jsonb_object_keys(p_fields) loop
    v_type := jsonb_typeof(p_fields -> v_key);
    if v_key in ('full_name', 'mobile', 'date_of_birth', 'city', 'college', 'college_id_number', 'degree', 'branch',
                 'year_of_study') then
      if v_type <> 'string' then raise exception 'invalid_details:%', v_key using errcode = '22023'; end if;
    elsif v_key = 'graduation_year' then
      if v_type not in ('string', 'number') then raise exception 'invalid_details:%', v_key using errcode = '22023'; end if;
    elsif v_key in ('degree_other', 'whatsapp_number', 'college_location', 'college_email', 'section', 'college_batch',
                    'linkedin_url') then
      if v_type not in ('string', 'null') then raise exception 'invalid_details:%', v_key using errcode = '22023'; end if;
    elsif v_key = 'semester' then
      if v_type not in ('string', 'number', 'null') then raise exception 'invalid_details:%', v_key using errcode = '22023'; end if;
    elsif v_key = 'whatsapp_same_as_mobile' then
      if v_type <> 'boolean' then raise exception 'invalid_details:%', v_key using errcode = '22023'; end if;
    else
      raise exception 'invalid_details:%', v_key using errcode = '22023';
    end if;
  end loop;

  select * into v_reg from public.student_registrations r where r.user_id = v_uid for update;
  v_has_reg := found;
  if not v_has_reg and (p_fields - 'full_name') <> '{}'::jsonb then
    raise exception 'registration_required: complete your registration first' using errcode = '22023';
  end if;

  -- Validation (same limits as private.normalize_registration) ---------------------------------
  if p_fields ? 'full_name' and (v_name is null or char_length(v_name) not between 1 and 120) then
    raise exception 'invalid_details:full_name' using errcode = '22023';
  end if;
  if p_fields ? 'mobile' and v_mobile !~ '^[6-9][0-9]{9}$' then
    raise exception 'invalid_details:mobile' using errcode = '22023';
  end if;
  if p_fields ? 'date_of_birth' then
    if v_dob_txt is null or v_dob_txt !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      raise exception 'invalid_details:date_of_birth' using errcode = '22023';
    end if;
    begin
      v_dob := v_dob_txt::date;
    exception when others then
      raise exception 'invalid_details:date_of_birth' using errcode = '22023';
    end;
    if v_dob > (current_date - interval '14 years')::date or v_dob < (current_date - interval '80 years')::date then
      raise exception 'invalid_details:date_of_birth' using errcode = '22023';
    end if;
  end if;
  if p_fields ? 'city' and (v_city is null or char_length(v_city) not between 1 and 80) then
    raise exception 'invalid_details:city' using errcode = '22023';
  end if;
  if p_fields ? 'college' and (v_coll is null or char_length(v_coll) not between 1 and 160) then
    raise exception 'invalid_details:college' using errcode = '22023';
  end if;
  if p_fields ? 'college_id_number' and (v_cid is null or v_cid !~ '^[A-Z0-9]{1,40}$') then
    raise exception 'invalid_details:college_id_number' using errcode = '22023';
  end if;
  if p_fields ? 'degree' and (p_fields ->> 'degree') not in ('B.E.', 'B.Tech', 'B.Sc', 'BCA', 'B.Com', 'BBA', 'B.A.',
                                                               'M.Tech', 'M.Sc', 'MCA', 'MBA', 'Other') then
    raise exception 'invalid_details:degree' using errcode = '22023';
  end if;
  if p_fields ? 'branch' and (v_branch is null or char_length(v_branch) not between 1 and 100) then
    raise exception 'invalid_details:branch' using errcode = '22023';
  end if;
  if p_fields ? 'year_of_study' and (v_year is null or v_year not in ('1st year', '2nd year', '3rd year', '4th year',
                                                                      '5th year', 'Graduated')) then
    raise exception 'invalid_details:year_of_study' using errcode = '22023';
  end if;
  if p_fields ? 'graduation_year' then
    if v_grad is null or v_grad !~ '^[0-9]{4}$' then
      raise exception 'invalid_details:graduation_year' using errcode = '22023';
    end if;
    if v_grad::int not between 2024 and 2031 then -- cast only after the format check
      raise exception 'invalid_details:graduation_year' using errcode = '22023';
    end if;
  end if;
  if v_loc is not null and char_length(v_loc) > 160 then
    raise exception 'invalid_details:college_location' using errcode = '22023';
  end if;
  if v_cmail is not null and (char_length(v_cmail) > 254 or v_cmail !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$') then
    raise exception 'invalid_details:college_email' using errcode = '22023';
  end if;
  if v_sem is not null then
    if v_sem !~ '^[0-9]{1,2}$' then
      raise exception 'invalid_details:semester' using errcode = '22023';
    end if;
    if v_sem::int not between 1 and 10 then -- cast only after the format check
      raise exception 'invalid_details:semester' using errcode = '22023';
    end if;
  end if;
  if v_section is not null and (char_length(v_section) > 20 or v_section !~ '^[A-Za-z0-9]([A-Za-z0-9 ./-]*[A-Za-z0-9])?$') then
    raise exception 'invalid_details:section' using errcode = '22023';
  end if;
  if v_batch is not null and char_length(v_batch) > 60 then
    raise exception 'invalid_details:college_batch' using errcode = '22023';
  end if;
  if v_linkedin is not null and (char_length(v_linkedin) > 200
       or v_linkedin !~ '^https://([a-z]{2,3}\.)?linkedin\.com/(in|pub)/[A-Za-z0-9_%-]{2,100}/?$') then
    raise exception 'invalid_details:linkedin_url' using errcode = '22023';
  end if;

  if v_has_reg then
    -- Degree + "Other" degree, checked together on the values that will be stored.
    v_degree := case when p_fields ? 'degree' then p_fields ->> 'degree' else v_reg.degree end;
    v_dother := case when p_fields ? 'degree_other' then nullif(btrim(p_fields ->> 'degree_other'), '') else v_reg.degree_other end;
    if v_degree = 'Other' then
      if v_dother is null or char_length(v_dother) > 80 then
        raise exception 'invalid_details:degree_other' using errcode = '22023';
      end if;
    else
      v_dother := null; -- only kept for "Other"
    end if;
    -- WhatsApp: same as mobile, or its own number (checked together on the values that will be stored).
    v_wa_same := case when p_fields ? 'whatsapp_same_as_mobile' then (p_fields ->> 'whatsapp_same_as_mobile')::boolean
                      else v_reg.whatsapp_same_as_mobile end;
    v_wa_num  := case when p_fields ? 'whatsapp_number'
                      then nullif(regexp_replace(coalesce(p_fields ->> 'whatsapp_number', ''), '[\s-]', '', 'g'), '')
                      else v_reg.whatsapp_number end;
    if v_wa_same is false then
      if v_wa_num is null or v_wa_num !~ '^[6-9][0-9]{9}$' then
        raise exception 'invalid_details:whatsapp_number' using errcode = '22023';
      end if;
    else
      v_wa_num := null; -- only kept when WhatsApp is on another number
    end if;
  end if;

  -- Save (own rows only) -------------------------------------------------------------------------
  if p_fields ? 'full_name' or p_fields ? 'mobile' then
    update public.profiles p
       set full_name = case when p_fields ? 'full_name' then v_name else p.full_name end,
           phone     = case when p_fields ? 'mobile' then v_mobile else p.phone end
     where p.id = v_uid;
  end if;
  if v_has_reg and (p_fields - 'full_name') <> '{}'::jsonb then
    update public.student_registrations r
       set mobile_number           = case when p_fields ? 'mobile' then v_mobile else r.mobile_number end,
           date_of_birth           = case when p_fields ? 'date_of_birth' then v_dob else r.date_of_birth end,
           city                    = case when p_fields ? 'city' then v_city else r.city end,
           college                 = case when p_fields ? 'college' then v_coll else r.college end,
           college_id_number       = case when p_fields ? 'college_id_number' then v_cid else r.college_id_number end,
           degree                  = v_degree,
           degree_other            = v_dother,
           branch                  = case when p_fields ? 'branch' then v_branch else r.branch end,
           year_of_study           = case when p_fields ? 'year_of_study' then v_year else r.year_of_study end,
           graduation_year         = case when p_fields ? 'graduation_year' then v_grad::smallint else r.graduation_year end,
           whatsapp_same_as_mobile = v_wa_same,
           whatsapp_number         = v_wa_num,
           college_location        = case when p_fields ? 'college_location' then v_loc else r.college_location end,
           college_email           = case when p_fields ? 'college_email' then v_cmail else r.college_email end,
           semester                = case when p_fields ? 'semester' then v_sem::smallint else r.semester end,
           section                 = case when p_fields ? 'section' then v_section else r.section end,
           college_batch           = case when p_fields ? 'college_batch' then v_batch else r.college_batch end,
           linkedin_url            = case when p_fields ? 'linkedin_url' then v_linkedin else r.linkedin_url end
     where r.user_id = v_uid;
  end if;

  select jsonb_build_object(
           'full_name', p.full_name, 'mobile', coalesce(r.mobile_number, p.phone), 'date_of_birth', r.date_of_birth,
           'city', r.city, 'college', r.college, 'college_id_number', r.college_id_number, 'degree', r.degree,
           'degree_other', r.degree_other, 'branch', r.branch, 'year_of_study', r.year_of_study,
           'graduation_year', r.graduation_year, 'whatsapp_same_as_mobile', r.whatsapp_same_as_mobile,
           'whatsapp_number', r.whatsapp_number, 'college_location', r.college_location, 'college_email', r.college_email,
           'semester', r.semester, 'section', r.section, 'college_batch', r.college_batch, 'linkedin_url', r.linkedin_url)
    into v_out
    from public.profiles p left join public.student_registrations r on r.user_id = p.id
   where p.id = v_uid;
  return v_out;
end;
$$;

comment on function public.update_my_details(jsonb) is
  'Signed-in student edits their OWN name, mobile, WhatsApp, date of birth, city, college details and LinkedIn (Profile page). Same limits as registration; College ID uppercase letters and digits. Returns the saved details.';

revoke all on function public.update_my_details(jsonb) from public, anon, authenticated;
grant execute on function public.update_my_details(jsonb) to authenticated;

-- Self-checks ------------------------------------------------------------------------------------
do $$
begin
  if not has_function_privilege('authenticated', 'public.update_my_details(jsonb)', 'execute')
     or has_function_privilege('anon', 'public.update_my_details(jsonb)', 'execute') then
    raise exception 'update_my_details privileges are wrong';
  end if;
  if has_table_privilege('authenticated', 'public.student_registrations', 'update')
     or has_table_privilege('authenticated', 'public.student_registrations', 'insert') then
    raise exception 'student_registrations must stay read-only for the API';
  end if;
  if (select count(*) from pg_constraint where conrelid = 'public.student_registrations'::regclass and conname in (
        'student_registrations_whatsapp_chk', 'student_registrations_college_location_chk',
        'student_registrations_college_email_chk', 'student_registrations_semester_chk',
        'student_registrations_section_chk', 'student_registrations_college_batch_chk',
        'student_registrations_linkedin_url_chk')) <> 7 then
    raise exception 'new detail checks missing';
  end if;
end $$;

commit;
