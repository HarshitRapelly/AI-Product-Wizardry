-- READ-ONLY verification of 20261209003900 (profile photo and resume: private Storage, own files only).
-- SELECT only: safe on production. Every *_ok column must be true.
-- The policies are compared with the ones in the migration (md5 of their name, command and expressions, taken on
-- staging after applying the same file). The behaviour is checked by tests/profile_files_checks.sql (staging only).
select
  (select count(*) from storage.buckets where id = 'profile-photos' and public = false and file_size_limit = 2097152
     and allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'])
  + (select count(*) from storage.buckets where id = 'resumes' and public = false and file_size_limit = 5242880
     and allowed_mime_types = array['application/pdf']) = 2                                              as buckets_ok,
  (select md5(string_agg(polname || ':' || polcmd::text || ':' || pg_get_expr(polqual, polrelid) || ':'
                         || pg_get_expr(polwithcheck, polrelid), '|' order by polname))
     from pg_policy where polrelid = 'storage.objects'::regclass
      and polname in ('Students manage their own profile photo', 'Students manage their own resume'))
    = '23c4f9eecb8de10ec19441543a02f92c'                                                                 as policies_ok,
  (select bool_and(polroles = array['authenticated'::regrole::oid]) from pg_policy
    where polrelid = 'storage.objects'::regclass
      and polname in ('Students manage their own profile photo', 'Students manage their own resume'))     as authenticated_only_ok;
