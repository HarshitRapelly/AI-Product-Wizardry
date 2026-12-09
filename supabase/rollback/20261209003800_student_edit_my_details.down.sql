-- ROLLBACK of 20261209003800 — students can no longer edit their details on the Profile page.
-- Removes the function. profiles.full_name stays editable by its owner (Migration 1), exactly as before.
--
-- The new optional columns are KEPT by default (they may hold details students have entered; nothing reads them once
-- the app is rolled back). To remove them as well — this DELETES those details — uncomment section 2.
begin;

drop function if exists public.update_my_details(jsonb);

-- 2. (optional, deletes data) the new columns and their checks
-- alter table public.student_registrations
--   drop constraint if exists student_registrations_whatsapp_chk,
--   drop constraint if exists student_registrations_college_location_chk,
--   drop constraint if exists student_registrations_college_email_chk,
--   drop constraint if exists student_registrations_semester_chk,
--   drop constraint if exists student_registrations_section_chk,
--   drop constraint if exists student_registrations_college_batch_chk,
--   drop constraint if exists student_registrations_linkedin_url_chk,
--   drop column if exists whatsapp_same_as_mobile,
--   drop column if exists whatsapp_number,
--   drop column if exists college_location,
--   drop column if exists college_email,
--   drop column if exists semester,
--   drop column if exists section,
--   drop column if exists college_batch,
--   drop column if exists linkedin_url;

commit;
