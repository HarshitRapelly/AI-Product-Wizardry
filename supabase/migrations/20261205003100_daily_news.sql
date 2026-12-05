-- =============================================================================
-- 20261205003100 — Daily news on the dashboard: 5 headlines a day from public feeds
-- =============================================================================
-- Run AFTER 20261124001000 (admin access: private.require_admin / private.audit) and 20261201002600
-- (extensions pg_cron + pg_net). Single transaction; re-runnable.
--
-- WHAT IT DOES
--   1. private.news_sources: the feeds read (an admin-approved list; started with 2):
--        Google AI Blog  https://blog.google/innovation-and-ai/technology/ai/rss/
--        TechCrunch      https://techcrunch.com/category/artificial-intelligence/feed/
--      Only the headline, the source name (the credit), the date and the link to the original article are kept
--      and shown. No article text or images are stored. TechCrunch's RSS terms: credit TechCrunch, link to the
--      full article, do not change the headline.
--   2. private.news_fetches: one row per feed request (pg_net), with the result.
--      private.news_items: one row per article seen in a feed (unique link). Skipped, never shown:
--        associated_press  Associated Press stories (TechCrunch's terms forbid redisplaying AP material)
--        paid              posts for paying subscribers only (a Substack preview ends with "Read more")
--        off_topic         headline contains a word of private.news_skip_words (chips, politics, lawsuits …)
--      private.news_picks: the 5 headlines of each day (IST). An article is picked at most once, ever.
--   3. Daily pick (private.news_pick): newest first (published in the last 2 days, then up to 7 days), one
--      source after the other (Google AI Blog, TechCrunch, Google AI Blog, …), at most 5. Only empty places
--      are filled, so the 5 stay the same all day; an admin hiding a headline frees its place and it is
--      refilled at once.
--   4. Scheduler: pg_cron job "daily-news" every 10 minutes from 6:30 to 9:20 AM IST calls private.news_tick():
--      collects feed responses, picks the day's 5 from 7:00 AM IST, requests the feeds again before 7:00 AM
--      (or while fewer than 5 are picked) unless a feed was read in the last 2 hours. Keeps 30 days of data.
--   5. API:
--        public.news_today()                 signed-in users: the latest day's headlines (today's from 7:00 AM
--                                            IST, before that yesterday's): title, url, source, published_at, day,
--                                            popup_seen (the caller closed the daily pop-up for that day)
--        public.news_popup_dismiss(day)      signed-in users: records that they closed the daily news pop-up for
--                                            that day (private.news_popup_dismissals), so it is not shown again
--                                            that day on any device; the headlines stay on the dashboard card
--        public.admin_news_today()           admins: the same, with item ids
--        public.admin_news_sources()         admins: each feed and its last read (ok / error)
--        public.admin_hide_news_item(id)     admins: hides a headline for good and refills its place (audit log)
--
-- NOT CHANGED: any existing table, function or cron job.
--
-- ROLLBACK: supabase/rollback/20261205003100_daily_news.down.sql
-- VERIFY:   supabase/tests/20261205003100_daily_news_readonly_verification.sql
-- TESTS:    supabase/tests/daily_news_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.require_admin()') is null or to_regprocedure('private.audit(uuid,text,uuid,jsonb)') is null then
    raise exception '20261124001000 (admin access) must be applied before 20261205003100';
  end if;
end $$;

create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

-- 1. Tables ---------------------------------------------------------------------------------
create table if not exists private.news_sources (
  id        text     primary key check (id ~ '^[a-z0-9_]{2,40}$'),
  name      text     not null check (char_length(name) between 2 and 60),
  feed_url  text     not null check (feed_url ~ '^https://\S+$' and char_length(feed_url) <= 500),
  priority  smallint not null default 1,
  active    boolean  not null default true
);
comment on table private.news_sources is
  'Feeds read for the dashboard news (name = the credit shown next to each headline). priority: order within a round of the daily pick.';

insert into private.news_sources (id, name, feed_url, priority) values
  ('google_ai',     'Google AI Blog', 'https://blog.google/innovation-and-ai/technology/ai/rss/',       1),
  ('techcrunch_ai', 'TechCrunch',     'https://techcrunch.com/category/artificial-intelligence/feed/', 2)
on conflict (id) do update set name = excluded.name, feed_url = excluded.feed_url, priority = excluded.priority;

create table if not exists private.news_fetches (
  id            bigint      generated always as identity primary key,
  source_id     text        not null references private.news_sources (id) on delete cascade,
  request_id    bigint      not null,
  requested_at  timestamptz not null default now(),
  processed_at  timestamptz,
  status        text        not null default 'requested' check (status in ('requested', 'ok', 'failed')),
  items_found   integer,
  items_new     integer,
  error         text        check (error is null or char_length(error) <= 500)
);
create index if not exists news_fetches_source_idx on private.news_fetches (source_id, requested_at desc);
comment on table private.news_fetches is 'One row per feed request made through pg_net, with its result.';

create table if not exists private.news_items (
  id            bigint      generated always as identity primary key,
  source_id     text        not null references private.news_sources (id) on delete cascade,
  url           text        not null unique check (url ~ '^https://\S+$' and char_length(url) <= 1000),
  title         text        not null check (char_length(title) between 1 and 400),
  published_at  timestamptz not null,
  author        text        check (author is null or char_length(author) <= 200),
  skip_reason   text        check (skip_reason is null or skip_reason in ('associated_press', 'paid', 'off_topic')),
  hidden_at     timestamptz,
  hidden_by     uuid,
  fetched_at    timestamptz not null default now()
);
create index if not exists news_items_published_idx on private.news_items (published_at desc);
comment on table private.news_items is
  'Articles seen in the feeds: headline, link, date only. skip_reason set = never shown; hidden_at set = hidden by an admin.';

create table if not exists private.news_picks (
  day        date        not null,
  slot       smallint    not null check (slot between 1 and 5),
  item_id    bigint      not null unique references private.news_items (id) on delete cascade,
  picked_at  timestamptz not null default now(),
  primary key (day, slot)
);
comment on table private.news_picks is 'The 5 headlines of each day (IST). item_id unique: an article is never shown on two days.';

create table if not exists private.news_skip_words (
  word text primary key check (word ~ '^[a-z0-9][a-z0-9 ''-]{1,39}$')
);
comment on table private.news_skip_words is
  'Headlines containing one of these words (whole words, any case) are not shown: off-topic for a product management audience.';
insert into private.news_skip_words (word) values
  ('trump'), ('senate'), ('congress'), ('election'), ('pentagon'), ('military'),
  ('lawsuit'), ('sues'), ('sued'), ('court'), ('judge'), ('probe'), ('testimony'), ('hearing'), ('sec filing'),
  ('tariff'), ('tariffs'), ('chip'), ('chips'), ('chipmaker'), ('chipmakers'), ('semiconductor'), ('semiconductors'), ('tsmc'),
  ('stocks'), ('stock price'), ('earnings')
on conflict (word) do nothing;

create table if not exists private.news_popup_dismissals (
  user_id       uuid        not null references auth.users (id) on delete cascade,
  day           date        not null,
  dismissed_at  timestamptz not null default now(),
  primary key (user_id, day)
);
comment on table private.news_popup_dismissals is
  'The user closed the daily news pop-up for the headlines of this day (IST): not shown again to them that day, on any device.';

alter table private.news_sources          enable row level security;
alter table private.news_fetches          enable row level security;
alter table private.news_items            enable row level security;
alter table private.news_picks            enable row level security;
alter table private.news_skip_words       enable row level security;
alter table private.news_popup_dismissals enable row level security;
revoke all on table private.news_sources, private.news_fetches, private.news_items, private.news_picks, private.news_skip_words,
                    private.news_popup_dismissals
  from public, anon, authenticated;

-- 2. Reading feeds --------------------------------------------------------------------------
-- Text of a feed field as a reader sees it. xpath string() returns the value XML-escaped; a CDATA title can
-- contain HTML tags and entities (&#038;, &rsquo; …).
create or replace function private.news_text(p text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  t text := coalesce(p, '');
  m text[];
  c integer;
begin
  t := replace(replace(replace(replace(replace(t, '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&apos;', ''''), '&amp;', '&');
  t := regexp_replace(t, '</?[a-zA-Z][^>]*>', ' ', 'g');
  loop
    m := regexp_match(t, '(&#([0-9]{1,7});)');
    exit when m is null;
    c := m[2]::integer;
    t := replace(t, m[1], case when c between 32 and 1114111 and c not between 55296 and 57343 then chr(c) else ' ' end);
  end loop;
  loop
    m := regexp_match(t, '(&#[xX]([0-9a-fA-F]{1,6});)');
    exit when m is null;
    c := ('x' || lpad(m[2], 8, '0'))::bit(32)::integer;
    t := replace(t, m[1], case when c between 32 and 1114111 and c not between 55296 and 57343 then chr(c) else ' ' end);
  end loop;
  t := replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(t,
         '&nbsp;', ' '), '&hellip;', '…'), '&mdash;', '—'), '&ndash;', '–'), '&rsquo;', '’'), '&lsquo;', '‘'),
         '&rdquo;', '”'), '&ldquo;', '“'), '&quot;', '"'), '&lt;', '<'), '&gt;', '>'), '&amp;', '&');
  return btrim(regexp_replace(t, '\s+', ' ', 'g'));
end;
$$;
revoke all on function private.news_text(text) from public, anon, authenticated;

-- Stores the items of one RSS document; returns how many items it had and how many were new.
create or replace function private.news_store(p_source text, p_doc xml)
returns table (items_found integer, items_new integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  ns constant text[] := array[array['dc', 'http://purl.org/dc/elements/1.1/'],
                              array['content', 'http://purl.org/rss/1.0/modules/content/']];
  it xml;
  v_title text; v_url text; v_pub timestamptz; v_author text; v_body text; v_skip text;
  n_found integer := 0; n_new integer := 0;
begin
  foreach it in array xpath('/rss/channel/item', p_doc) loop
    n_found := n_found + 1;
    v_title := left(private.news_text((xpath('string(/item/title)', it))[1]::text), 400);
    v_url := private.news_text((xpath('string(/item/link)', it))[1]::text);
    continue when v_title = '' or v_url !~ '^https://\S+$' or char_length(v_url) > 1000;
    begin
      v_pub := nullif(private.news_text((xpath('string(/item/pubDate)', it))[1]::text), '')::timestamptz;
    exception when others then
      v_pub := null;
    end;
    continue when v_pub is null;
    v_author := nullif(left(private.news_text((xpath('string(/item/dc:creator)', it, ns))[1]::text), 200), '');
    v_body := private.news_text((xpath('string(/item/content:encoded)', it, ns))[1]::text);
    v_skip := case
      when v_author ~* 'associated press' or v_title ~ '\(AP\)' then 'associated_press'
      when v_body ~* 'read more$' then 'paid'
      when exists (select 1 from private.news_skip_words w where v_title ~* ('\m' || w.word || '\M')) then 'off_topic'
    end;
    insert into private.news_items (source_id, url, title, published_at, author, skip_reason)
    values (p_source, v_url, v_title, least(v_pub, now()), v_author, v_skip)
    on conflict (url) do nothing;
    if found then n_new := n_new + 1; end if;
  end loop;
  return query select n_found, n_new;
end;
$$;
revoke all on function private.news_store(text, xml) from public, anon, authenticated;

-- Requests each active feed that has no request waiting and was not read in the last 2 hours.
create or replace function private.news_request_feeds()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  s record;
  n integer := 0;
begin
  for s in
    select ns.id, ns.feed_url from private.news_sources ns
     where ns.active
       and not exists (select 1 from private.news_fetches f
                        where f.source_id = ns.id
                          and (f.status = 'requested' or (f.status = 'ok' and f.processed_at > now() - interval '2 hours')))
  loop
    insert into private.news_fetches (source_id, request_id)
    values (s.id, net.http_get(
      url := s.feed_url,
      headers := jsonb_build_object('User-Agent', 'AIProductWizardryNews/1.0 (+https://aiproductwizardry.com)',
                                    'Accept', 'application/rss+xml, application/xml;q=0.9, text/xml;q=0.8'),
      timeout_milliseconds := 20000));
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.news_request_feeds() from public, anon, authenticated;

-- Reads the responses of waiting requests (pg_net answers after the requesting transaction commits).
create or replace function private.news_collect()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  f record;
  r record;
  v_found integer;
  v_new integer;
  n integer := 0;
begin
  for f in select * from private.news_fetches where status = 'requested' order by id loop
    select x.status_code, x.content, x.timed_out, x.error_msg into r from net._http_response x where x.id = f.request_id;
    if not found then
      if f.requested_at < now() - interval '10 minutes' then
        update private.news_fetches set status = 'failed', processed_at = now(), error = 'no response' where id = f.id;
      end if;
      continue;
    end if;
    begin
      if coalesce(r.timed_out, false) or r.status_code is distinct from 200 then
        raise exception 'HTTP % %', coalesce(r.status_code::text, '-'),
          coalesce(left(r.error_msg, 200), case when r.timed_out then 'timed out' else '' end);
      end if;
      if r.content is null or not xml_is_well_formed_document(r.content) then
        raise exception 'the feed is not well-formed XML';
      end if;
      select s.items_found, s.items_new into v_found, v_new from private.news_store(f.source_id, xmlparse(document r.content)) s;
      update private.news_fetches set status = 'ok', processed_at = now(), items_found = v_found, items_new = v_new, error = null
       where id = f.id;
    exception when others then
      update private.news_fetches set status = 'failed', processed_at = now(), error = left(sqlerrm, 500) where id = f.id;
    end;
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.news_collect() from public, anon, authenticated;

-- 3. Daily pick -----------------------------------------------------------------------------
-- Fills the empty places of p_day (at most 5) with articles published before p_now: last 2 days first, then up
-- to 7 days; round by round over the sources (priority order), newest first. Returns how many were added.
create or replace function private.news_pick(p_day date, p_now timestamptz default now())
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_added integer;
begin
  with free as (
    select g.slot::smallint as slot, row_number() over (order by g.slot) as k
      from generate_series(1, 5) as g(slot)
     where not exists (select 1 from private.news_picks p where p.day = p_day and p.slot = g.slot)
  ), pool as (
    select i.id, i.published_at, s.priority,
           row_number() over (partition by i.source_id order by i.published_at desc, i.id desc) as rn
      from private.news_items i
      join private.news_sources s on s.id = i.source_id and s.active
     where i.skip_reason is null and i.hidden_at is null
       and i.published_at > p_now - interval '7 days' and i.published_at <= p_now
       and not exists (select 1 from private.news_picks p where p.item_id = i.id)
  ), cand as (
    select pool.id,
           row_number() over (order by (pool.published_at > p_now - interval '2 days') desc, pool.rn, pool.priority,
                                       pool.published_at desc, pool.id desc) as k
      from pool
  )
  insert into private.news_picks (day, slot, item_id)
  select p_day, free.slot, cand.id from free join cand on cand.k = free.k
  on conflict do nothing;
  get diagnostics v_added = row_count;
  return v_added;
end;
$$;
revoke all on function private.news_pick(date, timestamptz) from public, anon, authenticated;

-- Called by the cron job.
create or replace function private.news_tick()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_time time := (now() at time zone 'Asia/Kolkata')::time;
begin
  perform private.news_collect();
  if v_time >= time '07:00' then
    perform private.news_pick(v_today, now());
  end if;
  if v_time < time '07:00' or (select count(*) from private.news_picks p where p.day = v_today) < 5 then
    perform private.news_request_feeds();
  end if;
  delete from private.news_items i where i.published_at < now() - interval '30 days';
  delete from private.news_fetches f where f.requested_at < now() - interval '30 days';
  delete from private.news_popup_dismissals d where d.day < v_today - 30;
end;
$$;
comment on function private.news_tick() is
  'pg_cron job daily-news (6:30–9:20 AM IST, every 10 min): collect feed responses, pick the day''s 5 from 7:00 AM IST, request feeds.';
revoke all on function private.news_tick() from public, anon, authenticated;

-- 4. API ------------------------------------------------------------------------------------
drop function if exists public.news_today();   -- re-runnable when the result columns change
create function public.news_today()
returns table (title text, url text, source text, published_at timestamptz, day date, popup_seen boolean)
language sql
stable
security definer
set search_path = ''
as $$
  with d as (
    select max(p.day) as day from private.news_picks p
     where p.day <= (now() at time zone 'Asia/Kolkata')::date
  )
  select i.title, i.url, s.name, i.published_at, p.day,
         exists (select 1 from private.news_popup_dismissals x where x.user_id = (select auth.uid()) and x.day = p.day)
    from d
    join private.news_picks p on p.day = d.day
    join private.news_items i on i.id = p.item_id and i.hidden_at is null
    join private.news_sources s on s.id = i.source_id
   order by i.published_at desc, i.id desc
   limit 5;
$$;
comment on function public.news_today() is
  'Signed-in users: the latest day''s news headlines (today''s from 7:00 AM IST, before that yesterday''s). Headline, link, source, date; popup_seen = the caller closed that day''s pop-up.';
revoke all on function public.news_today() from public, anon, authenticated;
grant execute on function public.news_today() to authenticated;

create or replace function public.news_popup_dismiss(p_day date)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  if v_uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_day is null or p_day > v_today or p_day < v_today - 7 then
    raise exception 'invalid_day: %', p_day using errcode = '22023';
  end if;
  insert into private.news_popup_dismissals (user_id, day) values (v_uid, p_day)
  on conflict (user_id, day) do nothing;
end;
$$;
comment on function public.news_popup_dismiss(date) is
  'Signed-in users: the caller closed the daily news pop-up for the headlines of p_day (IST); it is not shown again that day.';
revoke all on function public.news_popup_dismiss(date) from public, anon, authenticated;
grant execute on function public.news_popup_dismiss(date) to authenticated;

create or replace function public.admin_news_today()
returns table (item_id bigint, title text, url text, source text, published_at timestamptz, day date)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return query
    with d as (
      select max(p.day) as day from private.news_picks p
       where p.day <= (now() at time zone 'Asia/Kolkata')::date
    )
    select i.id, i.title, i.url, s.name, i.published_at, p.day
      from d
      join private.news_picks p on p.day = d.day
      join private.news_items i on i.id = p.item_id and i.hidden_at is null
      join private.news_sources s on s.id = i.source_id
     order by i.published_at desc, i.id desc;
end;
$$;
comment on function public.admin_news_today() is 'Admins: the headlines students see now, with item ids (to hide one).';
revoke all on function public.admin_news_today() from public, anon, authenticated;
grant execute on function public.admin_news_today() to authenticated;

create or replace function public.admin_news_sources()
returns table (id text, name text, active boolean, last_read_at timestamptz, last_status text, last_error text, items_7d integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_admin();
  return query
    select s.id, s.name, s.active, f.processed_at, f.status, f.error,
           (select count(*)::integer from private.news_items i
             where i.source_id = s.id and i.published_at > now() - interval '7 days'
               and i.skip_reason is null and i.hidden_at is null)
      from private.news_sources s
      left join lateral (select x.processed_at, x.status, x.error from private.news_fetches x
                          where x.source_id = s.id and x.status <> 'requested'
                          order by x.id desc limit 1) f on true
     order by s.priority, s.id;
end;
$$;
comment on function public.admin_news_sources() is 'Admins: each news feed, its last read (ok / failed + error) and usable articles of the last 7 days.';
revoke all on function public.admin_news_sources() from public, anon, authenticated;
grant execute on function public.admin_news_sources() to authenticated;

create or replace function public.admin_hide_news_item(p_item_id bigint)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := private.require_admin();
  v_item record;
  v_day date;
  v_refilled integer := 0;
begin
  update private.news_items i set hidden_at = now(), hidden_by = v_admin
   where i.id = p_item_id and i.hidden_at is null
  returning i.id, i.title, i.url, i.source_id into v_item;
  if not found then
    raise exception 'unknown_news_item: % is not a shown headline', p_item_id using errcode = 'P0002';
  end if;
  delete from private.news_picks p where p.item_id = p_item_id returning p.day into v_day;
  if v_day is not null then
    v_refilled := private.news_pick(v_day, now());
  end if;
  perform private.audit(v_admin, 'news_hide', null,
    jsonb_build_object('item_id', v_item.id, 'title', v_item.title, 'url', v_item.url, 'source', v_item.source_id,
                       'day', v_day, 'refilled', v_refilled));
  return v_refilled;
end;
$$;
comment on function public.admin_hide_news_item(bigint) is
  'Admins: hides a headline for good; its place in that day''s 5 is refilled with the next article. Recorded in the audit log.';
revoke all on function public.admin_hide_news_item(bigint) from public, anon, authenticated;
grant execute on function public.admin_hide_news_item(bigint) to authenticated;

-- 5. Scheduler (pg_cron runs in UTC: 01:00–03:50 UTC = 6:30–9:20 AM IST) --------------------
select cron.schedule('daily-news', '*/10 1-3 * * *', 'select private.news_tick()');

-- 6. Self-checks ----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['private.news_sources', 'private.news_fetches', 'private.news_items', 'private.news_picks',
                           'private.news_skip_words', 'private.news_popup_dismissals'] loop
    if not (select relrowsecurity from pg_class where oid = t::regclass)
       or has_table_privilege('authenticated', t, 'select') or has_table_privilege('anon', t, 'select') then
      raise exception 'self-check: % must not be reachable through the API', t;
    end if;
  end loop;
  if has_function_privilege('anon', 'public.news_today()', 'execute')
     or not has_function_privilege('authenticated', 'public.news_today()', 'execute')
     or has_function_privilege('anon', 'public.admin_hide_news_item(bigint)', 'execute')
     or has_function_privilege('anon', 'public.news_popup_dismiss(date)', 'execute')
     or not has_function_privilege('authenticated', 'public.news_popup_dismiss(date)', 'execute')
     or has_function_privilege('authenticated', 'private.news_tick()', 'execute')
     or has_function_privilege('authenticated', 'private.news_pick(date,timestamptz)', 'execute') then
    raise exception 'self-check: function privileges';
  end if;
  if not exists (select 1 from cron.job where jobname = 'daily-news' and schedule = '*/10 1-3 * * *' and active) then
    raise exception 'self-check: cron job daily-news';
  end if;
  if (select count(*) from private.news_sources where id in ('google_ai', 'techcrunch_ai')) <> 2 then
    raise exception 'self-check: the 2 news sources';
  end if;
  if private.news_text('Burn &amp;#038; Bust: &lt;em&gt;A&lt;/em&gt; &amp; It&amp;#8217;s') <> 'Burn & Bust: A & It’s' then
    raise exception 'self-check: news_text decoding';
  end if;
end $$;

commit;
