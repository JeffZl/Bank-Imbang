-- Two schemas: `core` holds every table and is never exposed, `api` holds the
-- only functions the apps can call.

create schema core;
create schema api;

revoke all on schema core from public;
revoke all on schema api from public;

-- PostgreSQL lets everyone execute a new function. Turn that off everywhere, so
-- each function has to be granted on purpose. This must be the global default:
-- revoking it for one schema has no effect.
alter default privileges for role postgres revoke execute on functions from public;

-- Supabase may also grant new objects in `public` to the app roles.
alter default privileges for role postgres in schema public
  revoke all on tables from anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke all on sequences from anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  revoke all on functions from anon, authenticated, service_role;

-- Every visitor signs in anonymously first, so `anon` gets nothing.
grant usage on schema api to authenticated;

-- Confirms that a session still belongs to an existing user. It reads the users
-- table because a token stays valid for a while after its user is deleted.
create function api.whoami()
returns table (user_id uuid, is_anonymous boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.is_anonymous
  from auth.users as u
  where u.id = (select auth.uid());
$$;

comment on function api.whoami() is
  'The signed-in user, or no row when the session no longer belongs to one.';

revoke execute on function api.whoami() from public, anon;
grant execute on function api.whoami() to authenticated;
