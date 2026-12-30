-- =============================================================================
-- 00_supabase_compat.sql: Supabase stand-ins for plain PostgreSQL (AWS RDS)
-- =============================================================================
-- Run ONCE on an empty database, BEFORE supabase/migrations/*.sql.
-- Connect as the RDS master user (postgres). Safe to run again: every step checks
-- whether it already exists.
--
-- The migrations were written for Supabase and depend on 7 things that plain
-- PostgreSQL does not have. This file creates stand-ins with the SAME names and
-- the same behaviour, so the migrations run unchanged:
--
--   1. Roles anon / authenticated / service_role (+ authenticator for the API)
--   2. Supabase's default permissions on schema public
--   3. auth.uid() and the auth.users table (+ cognito_sub to link Cognito logins)
--   4. storage.buckets / storage.objects / storage.foldername() (file rules; files live in S3)
--   5. extensions schema with pgcrypto
--   6. cron.job / cron.schedule(): records jobs only; the API server runs them
--   7. net.http_get / net.http_post: record requests only; vault.decrypted_secrets
--
-- The migrations also contain "create extension pg_cron / pg_net / supabase_vault".
-- RDS cannot install those three, so the migration runner skips exactly those
-- lines. Everything they would provide is stood in for here.
--
-- No passwords or secrets are in this file. The authenticator login has NO password
-- until one is set by hand on the server (\password authenticator).
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. Roles (same names and attributes as Supabase)
-- -----------------------------------------------------------------------------
--   anon           not signed in
--   authenticated  a signed-in user; RLS policies decide what they see
--   service_role   trusted server code; skips RLS (as on Supabase)
--   authenticator  the login the API server uses. It has no rights of its own and
--                  switches to one of the three roles above for each request
--                  (SET LOCAL ROLE), exactly as Supabase's API does.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    begin
      create role service_role nologin noinherit bypassrls;
    exception when insufficient_privilege then
      -- RDS may not let the master user hand out BYPASSRLS. Then service_role is
      -- created without it, and server code that must skip RLS connects as the
      -- table owner instead. Reported, not fatal.
      create role service_role nologin noinherit;
      raise warning 'aiw compat: service_role created WITHOUT bypassrls (not allowed on this server)';
    end;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then
    create role authenticator login noinherit;
  end if;
end
$$;

grant anon, authenticated, service_role to authenticator;

-- Let the master user switch into these roles (for testing policies with
-- "set local role authenticated"), without inheriting their rights.
-- Only a convenience for testing, so a refusal is reported, not fatal.
do $$
begin
  execute format('grant anon, authenticated, service_role to %I with inherit false, set true', current_user);
exception when others then
  raise warning 'aiw compat: could not let % switch roles for testing (%)', current_user, sqlerrm;
end
$$;

-- -----------------------------------------------------------------------------
-- 2. Supabase's default permissions on schema public
-- -----------------------------------------------------------------------------
-- On Supabase every new table, function and sequence in public is granted to the
-- three roles, and Row Level Security does the real protecting. The migrations
-- rely on this (they only REVOKE where something must be hidden), so it is copied
-- exactly. Objects created by the user running this file get these grants.
grant usage on schema public to anon, authenticated, service_role;

alter default privileges in schema public
  grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public
  grant all on functions to anon, authenticated, service_role;
alter default privileges in schema public
  grant all on sequences to anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 5. extensions schema + pgcrypto (done early: later sections use it)
-- -----------------------------------------------------------------------------
-- Used as extensions.gen_random_bytes() (student codes). Supabase keeps
-- extensions in their own schema and puts it on the search path.
create schema if not exists extensions;
grant usage on schema extensions to anon, authenticated, service_role;
create extension if not exists pgcrypto with schema extensions;

do $$
begin
  execute format('alter database %I set search_path = "$user", public, extensions', current_database());
end
$$;

-- -----------------------------------------------------------------------------
-- 3. auth: who is signed in, and the list of users
-- -----------------------------------------------------------------------------
create schema if not exists auth;
grant usage on schema auth to anon, authenticated, service_role;

-- auth.uid(): the signed-in user's id, or NULL.
-- Same definition as Supabase: reads the setting the API puts on each request.
-- For every request the API server runs, inside one transaction:
--   select set_config('request.jwt.claim.sub', '<user uuid>', true);
--   select set_config('request.jwt.claims', '{"sub":"<user uuid>","role":"authenticated"}', true);
--   set local role authenticated;
-- An empty setting means "nobody" (admin_pass_student_module relies on this).
create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;

comment on function auth.uid() is
  'AWS stand-in for Supabase auth.uid(): user id from request.jwt.claim.sub / request.jwt.claims, set per request by the API server.';

-- auth.users: one row per user account. Only the columns the migrations use, plus
-- a few Supabase standard ones. Passwords are NOT stored here: Cognito holds them.
--   id          keeps the user's Supabase id, so every linked table still matches
--               when data is copied over
--   cognito_sub the user's Cognito id, filled in when they first sign in on AWS
create table if not exists auth.users (
  id                  uuid primary key default gen_random_uuid(),
  cognito_sub         text unique,
  email               text,
  phone               text,
  email_confirmed_at  timestamptz,
  raw_app_meta_data   jsonb not null default '{}'::jsonb,
  raw_user_meta_data  jsonb not null default '{}'::jsonb,
  is_sso_user         boolean not null default false,
  is_anonymous        boolean not null default false,
  banned_until        timestamptz,
  last_sign_in_at     timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz
);

-- Same rule as Supabase: one account per email (SSO accounts excepted).
create unique index if not exists users_email_partial_key
  on auth.users (email) where is_sso_user = false;

comment on table auth.users is
  'AWS stand-in for Supabase auth.users. Written only by the API server (sign-up / first Cognito sign-in). No passwords.';

-- As on Supabase: anon and authenticated cannot read or change the user list.
revoke all on auth.users from public, anon, authenticated;
grant select on auth.users to service_role;

-- -----------------------------------------------------------------------------
-- 4. storage: file rules (the files themselves live in S3)
-- -----------------------------------------------------------------------------
-- The migrations' policies on storage.objects stay the single source of truth.
-- Before giving out an S3 upload or download link, the API server runs, as the
-- signed-in user (set local role authenticated):
--   upload:   insert into storage.objects (bucket_id, name) values (...)
--   download: select 1 from storage.objects where bucket_id = ... and name = ...
-- If the policies refuse, no link is given.
create schema if not exists storage;
grant usage on schema storage to anon, authenticated, service_role;

create table if not exists storage.buckets (
  id                  text primary key,
  name                text not null unique,
  owner               uuid,
  public              boolean not null default false,
  file_size_limit     bigint,
  allowed_mime_types  text[],
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

create table if not exists storage.objects (
  id                uuid primary key default gen_random_uuid(),
  bucket_id         text not null references storage.buckets (id),
  name              text not null,
  owner             uuid default auth.uid(),
  metadata          jsonb,
  path_tokens       text[] generated always as (string_to_array(name, '/')) stored,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  last_accessed_at  timestamptz not null default now(),
  unique (bucket_id, name)
);

alter table storage.buckets enable row level security;
alter table storage.objects enable row level security;

-- Same grants as Supabase; RLS policies (from the migrations) do the limiting.
grant all on storage.buckets to anon, authenticated, service_role;
grant all on storage.objects to anon, authenticated, service_role;

-- 'a/b/c.pdf' -> {a,b}   (same as Supabase)
create or replace function storage.foldername(name text)
returns text[]
language sql
immutable
as $$
  select (string_to_array(name, '/'))[1 : array_length(string_to_array(name, '/'), 1) - 1]
$$;

-- 'a/b/c.pdf' -> 'c.pdf'
create or replace function storage.filename(name text)
returns text
language sql
immutable
as $$
  select (string_to_array(name, '/'))[array_length(string_to_array(name, '/'), 1)]
$$;

-- 'a/b/c.pdf' -> 'pdf'
create or replace function storage.extension(name text)
returns text
language sql
immutable
as $$
  select split_part(storage.filename(name), '.', array_length(string_to_array(storage.filename(name), '.'), 1))
$$;

-- -----------------------------------------------------------------------------
-- 6. cron: scheduled jobs are recorded, not run
-- -----------------------------------------------------------------------------
-- The migrations call cron.schedule(...) and then check cron.job to confirm the job
-- exists. Here the job is only written down. The API server reads cron.job and runs
-- each active job's command on its schedule.
create schema if not exists cron;
revoke all on schema cron from public;

create table if not exists cron.job (
  jobid     bigserial primary key,
  schedule  text not null,
  command   text not null,
  nodename  text not null default 'localhost',
  nodeport  integer not null default 5432,
  database  text not null default current_database(),
  username  text not null default current_user,
  active    boolean not null default true,
  jobname   text unique
);

comment on table cron.job is
  'AWS stand-in for pg_cron. Jobs are run by the API server, not by the database.';

-- Same signature as pg_cron. Scheduling the same name again replaces it.
create or replace function cron.schedule(job_name text, schedule text, command text)
returns bigint
language sql
as $$
  insert into cron.job as j (jobname, schedule, command)
  values (job_name, schedule, command)
  on conflict (jobname) do update
    set schedule = excluded.schedule,
        command  = excluded.command,
        active   = true
  returning j.jobid
$$;

create or replace function cron.unschedule(job_name text)
returns boolean
language sql
as $$
  with d as (delete from cron.job where jobname = job_name returning 1)
  select exists (select 1 from d)
$$;

revoke all on all functions in schema cron from public;

-- -----------------------------------------------------------------------------
-- 7a. net: web requests are recorded, not sent
-- -----------------------------------------------------------------------------
-- Same signatures as pg_net. Each call is queued in net.http_request_queue and
-- returns its id. The API server can send queued requests and write the replies to
-- net._http_response, which is where the migrations read them.
create schema if not exists net;
revoke all on schema net from public;

create table if not exists net.http_request_queue (
  id                    bigserial primary key,
  method                text not null,
  url                   text not null,
  params                jsonb not null default '{}'::jsonb,
  headers               jsonb not null default '{}'::jsonb,
  body                  jsonb,
  timeout_milliseconds  integer not null,
  created               timestamptz not null default now()
);

create table if not exists net._http_response (
  id            bigint primary key,
  status_code   integer,
  content_type  text,
  headers       jsonb,
  content       text,
  timed_out     boolean,
  error_msg     text,
  created       timestamptz not null default now()
);

create or replace function net.http_get(
  url                   text,
  params                jsonb default '{}'::jsonb,
  headers               jsonb default '{}'::jsonb,
  timeout_milliseconds  integer default 5000
)
returns bigint
language sql
as $$
  insert into net.http_request_queue (method, url, params, headers, timeout_milliseconds)
  values ('GET', url, coalesce(params, '{}'::jsonb), coalesce(headers, '{}'::jsonb), timeout_milliseconds)
  returning id
$$;

create or replace function net.http_post(
  url                   text,
  body                  jsonb default '{}'::jsonb,
  params                jsonb default '{}'::jsonb,
  headers               jsonb default '{"Content-Type": "application/json"}'::jsonb,
  timeout_milliseconds  integer default 5000
)
returns bigint
language sql
as $$
  insert into net.http_request_queue (method, url, params, headers, body, timeout_milliseconds)
  values ('POST', url, coalesce(params, '{}'::jsonb), coalesce(headers, '{}'::jsonb), body, timeout_milliseconds)
  returning id
$$;

revoke all on all functions in schema net from public;

-- -----------------------------------------------------------------------------
-- 7b. vault: named settings for the jobs (URL + secret)
-- -----------------------------------------------------------------------------
-- The migrations read vault.decrypted_secrets by name. If a name is missing, the job
-- does nothing, so this starts EMPTY. The real secrets live in AWS Parameter Store.
-- The database itself is encrypted on disk (RDS encryption is on).
create schema if not exists vault;
revoke all on schema vault from public;

create table if not exists vault.secrets (
  id           uuid primary key default gen_random_uuid(),
  name         text unique,
  description  text not null default '',
  secret       text not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create or replace view vault.decrypted_secrets as
  select id, name, description, secret, secret as decrypted_secret, created_at, updated_at
    from vault.secrets;

-- Same signature as Supabase Vault.
create or replace function vault.create_secret(new_secret text, new_name text default null, new_description text default '')
returns uuid
language sql
as $$
  insert into vault.secrets (secret, name, description)
  values (new_secret, new_name, coalesce(new_description, ''))
  returning id
$$;

revoke all on all tables in schema vault from public, anon, authenticated, service_role;
revoke all on all functions in schema vault from public;

-- -----------------------------------------------------------------------------
-- Self-check: stop here if anything is missing
-- -----------------------------------------------------------------------------
do $$
begin
  if (select count(*) from pg_roles where rolname in ('anon', 'authenticated', 'service_role', 'authenticator')) <> 4 then
    raise exception 'aiw compat: roles missing';
  end if;
  if to_regprocedure('auth.uid()') is null
     or to_regclass('auth.users') is null
     or to_regclass('storage.buckets') is null
     or to_regclass('storage.objects') is null
     or to_regprocedure('storage.foldername(text)') is null
     or to_regprocedure('extensions.gen_random_bytes(integer)') is null
     or to_regclass('cron.job') is null
     or to_regprocedure('cron.schedule(text,text,text)') is null
     or to_regclass('net._http_response') is null
     or to_regprocedure('net.http_get(text,jsonb,jsonb,integer)') is null
     or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null
     or to_regclass('vault.decrypted_secrets') is null then
    raise exception 'aiw compat: a stand-in is missing';
  end if;
  -- auth.uid() must read the setting, and treat empty as nobody.
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
  if auth.uid() is distinct from '00000000-0000-0000-0000-000000000001'::uuid then
    raise exception 'aiw compat: auth.uid() does not read request.jwt.claim.sub';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
  if auth.uid() is distinct from '00000000-0000-0000-0000-000000000002'::uuid then
    raise exception 'aiw compat: auth.uid() does not read request.jwt.claims';
  end if;
  perform set_config('request.jwt.claims', '', true);
  if auth.uid() is not null then
    raise exception 'aiw compat: auth.uid() should be NULL when nobody is signed in';
  end if;
  if storage.foldername('a/b/c.pdf') <> array['a', 'b'] then
    raise exception 'aiw compat: storage.foldername() wrong';
  end if;
  raise notice 'aiw compat: all Supabase stand-ins in place';
end
$$;

commit;
