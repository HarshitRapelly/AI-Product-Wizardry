-- ROLLBACK of supabase/migrations/20261231007800_admin_my_upload_review.sql: removes the read-only function again.
-- The website then no longer shows the admin's own test review (the call fails quietly; nothing else depends on it).
begin;
drop function if exists public.admin_my_upload_review(uuid);
commit;
