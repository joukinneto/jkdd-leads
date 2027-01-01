-- Minimal copy of the Foundation objects JKDD Leads depends on. Tests only, never applied to Supabase.
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create schema auth; create schema private;
grant usage on schema auth, private to authenticated;
create function auth.uid() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('test.uid', true), ''), nullif(current_setting('request.jwt.claims', true), '')::jsonb->>'sub')::uuid $$;
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant execute on functions to anon, authenticated;
create table public.companies (id uuid primary key, display_name text, status text default 'active');
create table public.company_members (company_id uuid, user_id uuid, role text, status text);
create table public.capability_catalog (capability_key text primary key, module_key text, scope text, description text, status text);
create table public.role_capabilities (role_key text, capability_key text references public.capability_catalog, primary key (role_key, capability_key));
insert into public.capability_catalog values ('modules.field_crm.access','field_crm','company','CRM','active');
insert into public.role_capabilities values ('company_admin','modules.field_crm.access');
create function private.has_company_capability(p_company_id uuid, p_capability text) returns boolean language sql stable security definer as $$
  select exists (select 1 from public.company_members m join public.role_capabilities r on r.role_key = m.role
    where m.company_id = p_company_id and m.user_id = auth.uid() and m.status = 'active' and r.capability_key = p_capability) $$;
create table public.test_counters (company_id uuid, scope_key text, n bigint, primary key (company_id, scope_key));
create function private.allocate_foundation_friendly_number(p_company_id uuid, p_scope_key text, p_prefix text) returns bigint language sql security definer as $$
  insert into public.test_counters values (p_company_id, p_scope_key, 1) on conflict (company_id, scope_key) do update set n = test_counters.n + 1 returning n $$;
create function public.format_foundation_friendly_code(p_prefix text, p_number bigint) returns text language sql immutable as $$
  select p_prefix || '-' || case when length(p_number::text) < 3 then lpad(p_number::text, 3, '0') else p_number::text end $$;
create table private.test_rate (action text, key_hash text, n integer, primary key (action, key_hash));
create function public.connect_check_public_rate_limit(p_action text, p_key_hash text, p_limit integer, p_window_seconds integer) returns boolean language plpgsql security definer as $$
declare v integer; begin
  if length(p_key_hash) < 32 then raise exception 'key hash is invalid'; end if;
  insert into private.test_rate values (p_action, p_key_hash, 1) on conflict (action, key_hash) do update set n = test_rate.n + 1 returning n into v;
  return v <= p_limit; end $$;
insert into public.companies values ('00000000-0000-0000-0000-0000000000a1','Company A','active'),('00000000-0000-0000-0000-0000000000b1','Company B','active');
insert into public.company_members values
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-00000000aaaa','company_admin','active'),
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-00000000aaab','company_admin','active'),
  ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-00000000aaac','worker','active'),
  ('00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-00000000bbbb','company_admin','active');
