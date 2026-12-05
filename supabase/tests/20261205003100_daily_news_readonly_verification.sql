-- =============================================================================
-- 20261205003100 — read-only verification (safe on production: SELECT only, changes nothing)
-- =============================================================================
-- Expected right after applying: every *_ok column true; sources 2; skip_words 27. Before the first run of the
-- job (6:30 AM IST) or a manual first fill, items / picks are 0.
-- =============================================================================
select
  (select count(*) from private.news_sources where active) as sources,
  (select count(*) from private.news_skip_words) as skip_words,
  exists (select 1 from cron.job where jobname = 'daily-news' and schedule = '*/10 1-3 * * *' and active
            and command = 'select private.news_tick()') as cron_job_ok,
  (select bool_and(c.relrowsecurity) and not bool_or(has_table_privilege('authenticated', c.oid, 'select'))
                                     and not bool_or(has_table_privilege('anon', c.oid, 'select'))
     from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'private' and c.relname in ('news_sources', 'news_fetches', 'news_items', 'news_picks', 'news_skip_words',
                                                  'news_popup_dismissals')
  ) as tables_private_ok,
  (has_function_privilege('authenticated', 'public.news_today()', 'execute')
     and has_function_privilege('authenticated', 'public.news_popup_dismiss(date)', 'execute')
     and not has_function_privilege('anon', 'public.news_popup_dismiss(date)', 'execute')
     and not has_function_privilege('anon', 'public.news_today()', 'execute')
     and not has_function_privilege('anon', 'public.admin_hide_news_item(bigint)', 'execute')
     and not has_function_privilege('authenticated', 'private.news_tick()', 'execute')) as functions_ok,
  (select count(*) from private.news_items) as items,
  (select count(*) from private.news_items where skip_reason is null and hidden_at is null) as items_usable,
  (select count(*) from private.news_picks where day = (now() at time zone 'Asia/Kolkata')::date) as picked_today,
  (select count(*) from private.news_popup_dismissals where day = (now() at time zone 'Asia/Kolkata')::date) as popups_closed_today,
  (select string_agg(f.source_id || ':' || f.status, ', ' order by f.id)
     from (select distinct on (source_id) * from private.news_fetches order by source_id, id desc) f) as last_fetch_per_source;
