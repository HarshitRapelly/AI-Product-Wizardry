-- =============================================================================
-- ROLLBACK of 20261205003100 — daily news
-- =============================================================================
-- Removes the cron job, the news functions and the news tables (headlines, picks, fetch log, sources, skip
-- words, pop-up dismissals). Nothing else is touched. The dashboard then shows its "coming soon" note again (the website handles a
-- missing news_today function). Audit log rows of hidden headlines (action news_hide) are kept.
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'daily-news') then
    perform cron.unschedule('daily-news');
  end if;
end $$;

drop function if exists public.news_popup_dismiss(date);
drop function if exists public.admin_hide_news_item(bigint);
drop function if exists public.admin_news_sources();
drop function if exists public.admin_news_today();
drop function if exists public.news_today();
drop function if exists private.news_tick();
drop function if exists private.news_pick(date, timestamptz);
drop function if exists private.news_collect();
drop function if exists private.news_request_feeds();
drop function if exists private.news_store(text, xml);
drop function if exists private.news_text(text);

drop table if exists private.news_popup_dismissals;
drop table if exists private.news_picks;
drop table if exists private.news_items;
drop table if exists private.news_fetches;
drop table if exists private.news_skip_words;
drop table if exists private.news_sources;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'daily-news') or to_regclass('private.news_items') is not null
     or to_regprocedure('public.news_today()') is not null then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
