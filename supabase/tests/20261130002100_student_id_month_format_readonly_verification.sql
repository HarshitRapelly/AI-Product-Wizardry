-- Read-only verification of 20261130002100 (run with --read-only). Every boolean must be true.
select
  pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) like '%apw_mode_month_year%' as allocator_new_format,
  position('(v3_)?' in pg_get_functiondef('private.student_id_fresh_start()'::regprocedure)) > 0              as fresh_start_covers_new_counters,
  to_regclass('private.student_id_seq_v3_of_2026') is not null and to_regclass('private.student_id_seq_v3_on_2026') is not null
    and to_regclass('private.student_id_seq_v3_of_2027') is not null                                       as new_counters_exist,
  exists (select 1 from information_schema.columns where table_schema = 'private' and table_name = 'student_id_registry'
           and column_name = 'id_month')                                                                    as registry_has_month,
  pg_get_constraintdef((select oid from pg_constraint where conname = 'student_id_registry_number_key'
                         and conrelid = 'private.student_id_registry'::regclass)) like '%scheme%'           as number_key_per_scheme,
  (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
     and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') = 2 as registry_guarded,
  not exists (select 1 from public.student_registrations s
               where not exists (select 1 from private.student_id_registry r
                                  where r.student_code = s.student_code and r.user_id = s.user_id))         as every_code_recorded,
  not has_function_privilege('authenticated', 'private.allocate_student_id(uuid, text, timestamptz)', 'execute')
    and not has_sequence_privilege('authenticated', 'private.student_id_seq_v3_of_2026', 'usage')
    and not has_table_privilege('authenticated', 'private.student_id_registry', 'select')                  as not_reachable_by_api,
  (select count(*) from private.student_id_registry where scheme = 'apw_mode_month_year')                    as new_format_ids_issued,
  (select count(*) from public.student_registrations)                                                        as registrations;
