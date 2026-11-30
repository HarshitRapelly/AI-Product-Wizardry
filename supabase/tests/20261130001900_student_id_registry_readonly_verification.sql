-- Read-only verification of 20261130001900 (run with --read-only). Every boolean must be true;
-- the counts are for the release notes.
select
  to_regclass('private.student_id_registry') is not null                                                   as registry_exists,
  (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
     and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') = 2 as registry_guarded,
  not exists (select 1 from pg_constraint where conrelid = 'private.student_id_registry'::regclass and contype = 'f')  as registry_has_no_fk,
  not exists (select 1 from public.student_registrations s
               where not exists (select 1 from private.student_id_registry r
                                  where r.student_code = s.student_code and r.user_id = s.user_id))         as every_code_recorded,
  (select count(distinct student_code) from public.student_registrations) = (select count(*) from public.student_registrations) as codes_unique,
  not exists (select 1 from public.student_registrations s join private.admin_users a on a.user_id = s.user_id
               where s.student_code ~ '^APW(OF|ON)')                                                       as no_admin_has_new_id,
  to_regclass('private.student_id_seq_of_2026') is not null and to_regclass('private.student_id_seq_on_2026') is not null as counters_2026_exist,
  to_regprocedure('private.new_student_code()') is null                                                    as old_generator_gone,
  to_regprocedure('private.student_id_fresh_start()') is not null
    and not has_function_privilege('authenticated', 'private.student_id_fresh_start()', 'execute')        as fresh_start_owner_only,
  pg_get_functiondef('private.assign_student_code()'::regprocedure) like '%allocate_student_id%'           as trigger_uses_allocator,
  exists (select 1 from pg_trigger where tgrelid = 'public.student_registrations'::regclass
           and tgname = 'student_registrations_student_code_guard' and tgenabled = 'O')                    as immutability_guard_on,
  not has_function_privilege('authenticated', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute')
    and not has_function_privilege('anon', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute')
    and not has_table_privilege('authenticated', 'private.student_id_registry', 'select')
    and not has_sequence_privilege('authenticated', 'private.student_id_seq_of_2026', 'usage')          as not_reachable_by_api,
  exists (select 1 from pg_trigger where tgrelid = 'public.lesson_progress'::regclass
           and tgname = 'lesson_progress_online_locked' and tgenabled = 'O')                               as online_lock_trigger_on,
  (select count(*) from private.student_id_registry where scheme = 'legacy')                               as legacy_ids_recorded,
  (select count(*) from private.student_id_registry where scheme = 'apw_mode_year')                        as new_ids_issued,
  (select count(*) from public.student_registrations)                                                      as registrations;
