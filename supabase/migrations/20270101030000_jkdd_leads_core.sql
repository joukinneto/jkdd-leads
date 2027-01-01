-- JKDD Leads: shared lead storage (Development/Test).
-- Owner of this domain: joukinneto/jkdd-leads. JKDD Leads owns the lead until it is
-- qualified and handed off; Field CRM owns the opportunity from then on.
-- Reuses Foundation companies, membership, capabilities and friendly numbers.
-- Every write goes through a function that checks the capability; tables are read only.

insert into public.capability_catalog (capability_key, module_key, scope, description, status) values
  ('leads.read', 'jkdd_leads', 'company', 'Read JKDD Leads records, tasks and results.', 'active'),
  ('leads.manage', 'jkdd_leads', 'company', 'Create, contact, qualify and hand off leads, and manage intake forms.', 'active')
on conflict (capability_key) do nothing;

insert into public.role_capabilities (role_key, capability_key) values
  ('company_admin', 'leads.read'),
  ('company_admin', 'leads.manage')
on conflict do nothing;

-- ---------------------------------------------------------------- tables

create table public.leads_intake_forms (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  label text not null check (length(btrim(label)) between 1 and 80),
  source text not null check (source in ('website','google','social','referral','connect','other')),
  public_key text not null unique default replace(gen_random_uuid()::text, '-', ''),
  active boolean not null default true,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index leads_intake_forms_company_idx on public.leads_intake_forms (company_id);

create table public.leads_records (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  lead_number bigint not null,
  lead_code text not null,
  name text not null check (length(name) between 1 and 160),
  phone text check (phone ~ '^[0-9]{7,15}$'),
  email text check (length(email) <= 254),
  service text check (length(service) <= 160),
  location text check (length(location) <= 200),
  urgency text not null default 'unknown' check (urgency in ('now','30d','later','unknown')),
  budget text not null default 'unknown' check (budget in ('clear','unknown')),
  message text check (length(message) <= 4000),
  source text not null check (source in ('manual','phone','website','google','social','referral','connect','other')),
  intake_form_id uuid references public.leads_intake_forms(id),
  status text not null default 'NEW'
    check (status in ('NEW','CONTACTED','QUALIFIED','HANDED_OFF','ACCEPTED','DISQUALIFIED')),
  status_reason text,
  score integer not null default 0 check (score between 0 and 100),
  band text not null default 'LOW' check (band in ('HOT','WARM','NURTURE','LOW')),
  score_reasons jsonb not null default '[]'::jsonb,
  first_contact_at timestamptz,
  handed_off_at timestamptz,
  handoff_notes text,
  accepted_at timestamptz,
  opportunity_id uuid,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (company_id, lead_number)
);
create unique index leads_records_company_email_key on public.leads_records (company_id, email) where email is not null;
create unique index leads_records_company_phone_key on public.leads_records (company_id, phone) where phone is not null;
create index leads_records_company_created_idx on public.leads_records (company_id, created_at desc);
create index leads_records_form_idx on public.leads_records (intake_form_id);
comment on table public.leads_records is
  'JKDD Leads canonical lead record until qualification. Field CRM owns the opportunity after the handoff and keeps only source_lead_id.';
comment on column public.leads_records.opportunity_id is 'Field CRM opportunity that accepted this lead. Reference only.';

create table public.leads_evidence (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  lead_id uuid not null references public.leads_records(id),
  field text not null,
  value text not null,
  source_type text not null,
  strength text not null check (strength in ('candidate','corroborated','accepted','rejected')),
  recorded_by uuid,
  recorded_at timestamptz not null default now()
);
create index leads_evidence_lead_idx on public.leads_evidence (lead_id, recorded_at);
create index leads_evidence_company_idx on public.leads_evidence (company_id);

create table public.leads_tasks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  lead_id uuid not null references public.leads_records(id),
  kind text not null check (kind in ('FIRST_CONTACT','FOLLOW_UP')),
  reason text not null check (length(btrim(reason)) between 1 and 300),
  priority integer not null default 50,
  due_at timestamptz not null,
  status text not null default 'pending' check (status in ('pending','completed','cancelled')),
  lease_owner uuid,
  lease_until timestamptz,
  completed_by uuid,
  completed_at timestamptz,
  created_at timestamptz not null default now()
);
create index leads_tasks_open_idx on public.leads_tasks (company_id, due_at) where status = 'pending';
create index leads_tasks_lead_idx on public.leads_tasks (lead_id);

create table public.leads_events (
  id bigint generated always as identity primary key,
  company_id uuid not null references public.companies(id),
  lead_id uuid not null references public.leads_records(id),
  event_type text not null,
  payload jsonb not null default '{}'::jsonb,
  actor_id uuid,
  occurred_at timestamptz not null default now()
);
create index leads_events_lead_idx on public.leads_events (lead_id, id);
create index leads_events_company_idx on public.leads_events (company_id);
comment on table public.leads_events is 'Append-only history of each lead. No update path is exposed.';

alter table public.leads_intake_forms enable row level security;
alter table public.leads_records enable row level security;
alter table public.leads_evidence enable row level security;
alter table public.leads_tasks enable row level security;
alter table public.leads_events enable row level security;

revoke all on public.leads_intake_forms, public.leads_records, public.leads_evidence, public.leads_tasks, public.leads_events from anon, authenticated;
grant select on public.leads_intake_forms, public.leads_records, public.leads_evidence, public.leads_tasks, public.leads_events to authenticated;

create policy leads_intake_forms_read on public.leads_intake_forms for select to authenticated
  using (private.has_company_capability(company_id, 'leads.read'));
create policy leads_records_read on public.leads_records for select to authenticated
  using (private.has_company_capability(company_id, 'leads.read'));
create policy leads_evidence_read on public.leads_evidence for select to authenticated
  using (private.has_company_capability(company_id, 'leads.read'));
create policy leads_tasks_read on public.leads_tasks for select to authenticated
  using (private.has_company_capability(company_id, 'leads.read'));
create policy leads_events_read on public.leads_events for select to authenticated
  using (private.has_company_capability(company_id, 'leads.read'));

-- ---------------------------------------------------------------- internals

create function private.leads_require(p_company_id uuid, p_capability text) returns void
language plpgsql stable security definer set search_path to 'pg_catalog', 'public', 'private' as $$
begin
  if p_company_id is null or not private.has_company_capability(p_company_id, p_capability) then
    raise exception 'leads_not_allowed' using errcode = '42501';
  end if;
end $$;

create function private.leads_clean(p_value text, p_max integer) returns text
language sql immutable set search_path to 'pg_catalog' as $$
  select nullif(left(btrim(regexp_replace(coalesce(p_value, ''), '\s+', ' ', 'g')), p_max), '')
$$;

-- Same rule as p0/agentic-core.js: digits only, last 10 of a longer number.
create function private.leads_phone(p_value text) returns text
language sql immutable set search_path to 'pg_catalog' as $$
  select nullif(case when length(d) > 10 then right(d, 10) else d end, '')
  from (select regexp_replace(coalesce(p_value, ''), '\D', '', 'g') d) x
$$;

create function private.leads_log(p_lead public.leads_records, p_type text, p_payload jsonb) returns void
language sql security definer set search_path to 'pg_catalog', 'public' as $$
  insert into public.leads_events (company_id, lead_id, event_type, payload, actor_id)
  values ((p_lead).company_id, (p_lead).id, p_type, coalesce(p_payload, '{}'::jsonb), auth.uid())
$$;

-- Deterministic score. Same points and bands as p0/agentic-core.js (pilot heuristic, not ML).
create function private.leads_rescore(p_lead_id uuid) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public' as $$
declare
  l public.leads_records;
  r jsonb := '[]'::jsonb;
  s integer;
begin
  select * into l from public.leads_records where id = p_lead_id for update;
  if l.service is not null then r := r || jsonb_build_object('key', 'service', 'points', 30); end if;
  if l.location is not null then r := r || jsonb_build_object('key', 'location', 'points', 15); end if;
  if l.urgency = 'now' then r := r || jsonb_build_object('key', 'urgency_now', 'points', 20);
  elsif l.urgency = '30d' then r := r || jsonb_build_object('key', 'urgency_30d', 'points', 12);
  elsif l.urgency = 'later' then r := r || jsonb_build_object('key', 'urgency_later', 'points', 5); end if;
  if l.budget = 'clear' then r := r || jsonb_build_object('key', 'budget', 'points', 15); end if;
  if l.phone is not null then r := r || jsonb_build_object('key', 'phone', 'points', 10); end if;
  if l.email is not null then r := r || jsonb_build_object('key', 'email', 'points', 5); end if;
  if exists (select 1 from public.leads_evidence e where e.lead_id = l.id and e.strength in ('accepted','corroborated')) then
    r := r || jsonb_build_object('key', 'evidence', 'points', 5);
  end if;
  select least(100, coalesce(sum((x->>'points')::integer), 0)) into s from jsonb_array_elements(r) x;
  update public.leads_records set score = s, score_reasons = r, updated_at = now(),
    band = case when s >= 80 then 'HOT' when s >= 60 then 'WARM' when s >= 35 then 'NURTURE' else 'LOW' end
  where id = l.id returning * into l;
  return l;
end $$;

create function private.leads_record_evidence(p_lead public.leads_records, p_values jsonb, p_source_type text, p_strength text) returns void
language sql security definer set search_path to 'pg_catalog', 'public' as $$
  insert into public.leads_evidence (company_id, lead_id, field, value, source_type, strength, recorded_by)
  select (p_lead).company_id, (p_lead).id, e.key, e.value, p_source_type, p_strength, auth.uid()
  from jsonb_each_text(p_values) e
  where e.key in ('name','phone','email','service','location','urgency','budget')
    and coalesce(e.value, '') not in ('', 'unknown')
$$;

-- One person, one lead: matches by email, then phone, then name + location when there is neither.
create function private.leads_ingest(p_company_id uuid, p_lead jsonb, p_source text, p_form_id uuid, p_strength text) returns jsonb
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare
  v_name text := private.leads_clean(p_lead->>'name', 160);
  v_phone text := private.leads_phone(p_lead->>'phone');
  v_email text := lower(private.leads_clean(p_lead->>'email', 254));
  v_service text := private.leads_clean(p_lead->>'service', 160);
  v_location text := private.leads_clean(p_lead->>'location', 200);
  v_urgency text := coalesce(nullif(p_lead->>'urgency', ''), 'unknown');
  v_budget text := coalesce(nullif(p_lead->>'budget', ''), 'unknown');
  v_message text := nullif(left(btrim(coalesce(p_lead->>'message', '')), 4000), '');
  v_number bigint;
  l public.leads_records;
begin
  if v_name is null then raise exception 'leads_name_required' using errcode = '22023'; end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'leads_email_invalid' using errcode = '22023'; end if;
  if v_phone is not null and length(v_phone) < 7 then
    raise exception 'leads_phone_invalid' using errcode = '22023'; end if;
  if v_urgency not in ('now','30d','later','unknown') then v_urgency := 'unknown'; end if;
  if v_budget not in ('clear','unknown') then v_budget := 'unknown'; end if;

  perform pg_advisory_xact_lock(hashtextextended('jkdd_leads:' || p_company_id::text, 0));

  if v_email is not null then
    select * into l from public.leads_records where company_id = p_company_id and email = v_email;
  end if;
  if l.id is null and v_phone is not null then
    select * into l from public.leads_records where company_id = p_company_id and phone = v_phone;
  end if;
  if l.id is null and v_email is null and v_phone is null then
    select * into l from public.leads_records
    where company_id = p_company_id and lower(name) = lower(v_name)
      and lower(coalesce(location, '')) = lower(coalesce(v_location, ''))
    order by created_at limit 1;
  end if;

  if l.id is not null then
    perform private.leads_log(l, 'lead.duplicate_detected', jsonb_strip_nulls(jsonb_build_object(
      'source', p_source, 'name', v_name, 'phone', v_phone, 'email', v_email,
      'service', v_service, 'location', v_location, 'message', v_message)));
    if l.status not in ('HANDED_OFF','ACCEPTED') and not exists (
      select 1 from public.leads_tasks t where t.lead_id = l.id and t.status = 'pending') then
      insert into public.leads_tasks (company_id, lead_id, kind, reason, priority, due_at)
      values (p_company_id, l.id, 'FOLLOW_UP', 'The same person asked again.', 80, now());
    end if;
    return jsonb_build_object('lead_id', l.id, 'lead_code', l.lead_code, 'duplicate', true);
  end if;

  v_number := private.allocate_foundation_friendly_number(p_company_id, 'lead', 'LEAD');
  insert into public.leads_records (company_id, lead_number, lead_code, name, phone, email, service, location,
    urgency, budget, message, source, intake_form_id, created_by)
  values (p_company_id, v_number, public.format_foundation_friendly_code('LEAD', v_number), v_name, v_phone, v_email,
    v_service, v_location, v_urgency, v_budget, v_message, p_source, p_form_id, auth.uid())
  returning * into l;

  perform private.leads_record_evidence(l, to_jsonb(l), case when p_form_id is null then 'staff' else 'intake_form' end, p_strength);
  l := private.leads_rescore(l.id);
  insert into public.leads_tasks (company_id, lead_id, kind, reason, priority, due_at)
  values (p_company_id, l.id, 'FIRST_CONTACT', 'New lead waiting for the first contact.',
    case l.band when 'HOT' then 90 when 'WARM' then 70 when 'NURTURE' then 50 else 30 end, now());
  perform private.leads_log(l, 'lead.created', jsonb_build_object('source', p_source, 'score', l.score, 'band', l.band));
  return jsonb_build_object('lead_id', l.id, 'lead_code', l.lead_code, 'duplicate', false);
end $$;

-- Locks the lead and checks that the caller may change it.
create function private.leads_open(p_lead_id uuid) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare l public.leads_records;
begin
  select * into l from public.leads_records where id = p_lead_id for update;
  perform private.leads_require(l.company_id, 'leads.manage');
  return l;
end $$;

-- ---------------------------------------------------------------- staff functions

-- Companies where the signed-in person may use JKDD Leads.
create function public.leads_my_companies() returns table (company_id uuid, company_name text, can_manage boolean)
language sql stable security definer set search_path to 'pg_catalog', 'public', 'private' as $$
  select c.id, c.display_name, private.has_company_capability(c.id, 'leads.manage')
  from public.company_members m join public.companies c on c.id = m.company_id
  where m.user_id = auth.uid() and m.status = 'active' and c.status = 'active'
    and private.has_company_capability(c.id, 'leads.read')
  order by c.display_name
$$;

create function public.leads_create(p_company_id uuid, p_lead jsonb) returns jsonb
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare v_source text := coalesce(nullif(p_lead->>'source', ''), 'manual');
begin
  perform private.leads_require(p_company_id, 'leads.manage');
  if v_source not in ('manual','phone','website','google','social','referral','connect','other') then
    raise exception 'leads_source_invalid' using errcode = '22023'; end if;
  return private.leads_ingest(p_company_id, p_lead, v_source, null, 'accepted');
end $$;

create function public.leads_update(p_lead_id uuid, p_changes jsonb) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare
  l public.leads_records := private.leads_open(p_lead_id);
  n public.leads_records;
  v_diff jsonb;
begin
  if l.status in ('HANDED_OFF','ACCEPTED') then raise exception 'leads_already_handed_off' using errcode = '22023'; end if;
  n := l;
  if p_changes ? 'name' then n.name := private.leads_clean(p_changes->>'name', 160); end if;
  if p_changes ? 'phone' then n.phone := private.leads_phone(p_changes->>'phone'); end if;
  if p_changes ? 'email' then n.email := lower(private.leads_clean(p_changes->>'email', 254)); end if;
  if p_changes ? 'service' then n.service := private.leads_clean(p_changes->>'service', 160); end if;
  if p_changes ? 'location' then n.location := private.leads_clean(p_changes->>'location', 200); end if;
  if p_changes ? 'urgency' then n.urgency := coalesce(nullif(p_changes->>'urgency', ''), 'unknown'); end if;
  if p_changes ? 'budget' then n.budget := coalesce(nullif(p_changes->>'budget', ''), 'unknown'); end if;
  if p_changes ? 'message' then n.message := nullif(left(btrim(coalesce(p_changes->>'message', '')), 4000), ''); end if;
  if n.name is null then raise exception 'leads_name_required' using errcode = '22023'; end if;
  if n.email is not null and n.email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'leads_email_invalid' using errcode = '22023'; end if;
  if n.phone is not null and length(n.phone) < 7 then
    raise exception 'leads_phone_invalid' using errcode = '22023'; end if;

  select coalesce(jsonb_object_agg(a.key, a.value), '{}'::jsonb) into v_diff
  from jsonb_each(to_jsonb(n)) a join jsonb_each(to_jsonb(l)) b using (key) where a.value is distinct from b.value;
  if v_diff = '{}'::jsonb then return l; end if;

  begin
    update public.leads_records set name = n.name, phone = n.phone, email = n.email, service = n.service,
      location = n.location, urgency = n.urgency, budget = n.budget, message = n.message where id = l.id;
  exception when unique_violation then
    raise exception 'leads_contact_in_use' using errcode = '23505';
  end;
  perform private.leads_record_evidence(l, v_diff, 'staff', 'accepted');
  perform private.leads_log(l, 'lead.updated', v_diff);
  return private.leads_rescore(l.id);
end $$;

create function private.leads_add_follow_up(p_lead public.leads_records, p_due_at timestamptz, p_reason text) returns void
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare v_reason text := private.leads_clean(p_reason, 300);
begin
  if p_due_at is null or v_reason is null then raise exception 'leads_follow_up_needs_date_and_reason' using errcode = '22023'; end if;
  insert into public.leads_tasks (company_id, lead_id, kind, reason, priority, due_at)
  values ((p_lead).company_id, (p_lead).id, 'FOLLOW_UP', v_reason,
    case (p_lead).band when 'HOT' then 90 when 'WARM' then 70 else 50 end, p_due_at);
  perform private.leads_log(p_lead, 'follow_up.scheduled', jsonb_build_object('due_at', p_due_at, 'reason', v_reason));
end $$;

create function public.leads_schedule_follow_up(p_lead_id uuid, p_due_at timestamptz, p_reason text) returns void
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare l public.leads_records := private.leads_open(p_lead_id);
begin
  if l.status in ('HANDED_OFF','ACCEPTED','DISQUALIFIED') then raise exception 'leads_closed' using errcode = '22023'; end if;
  perform private.leads_add_follow_up(l, p_due_at, p_reason);
end $$;

-- Records a contact made by a person. Finishes the tasks already due for the lead.
create function public.leads_log_contact(p_lead_id uuid, p_channel text, p_outcome text, p_notes text default null,
  p_next_at timestamptz default null, p_next_reason text default null) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare l public.leads_records := private.leads_open(p_lead_id);
begin
  if l.status in ('HANDED_OFF','ACCEPTED','DISQUALIFIED') then raise exception 'leads_closed' using errcode = '22023'; end if;
  if p_channel not in ('phone','text','whatsapp','email','in_person') then raise exception 'leads_channel_invalid' using errcode = '22023'; end if;
  if p_outcome not in ('reached','no_answer','left_message') then raise exception 'leads_outcome_invalid' using errcode = '22023'; end if;
  update public.leads_records set first_contact_at = coalesce(first_contact_at, now()),
    status = case when status = 'NEW' then 'CONTACTED' else status end, updated_at = now() where id = l.id returning * into l;
  update public.leads_tasks set status = 'completed', completed_at = now(), completed_by = auth.uid()
  where lead_id = l.id and status = 'pending' and due_at <= now();
  perform private.leads_log(l, 'contact.logged', jsonb_strip_nulls(jsonb_build_object(
    'channel', p_channel, 'outcome', p_outcome, 'notes', nullif(left(btrim(coalesce(p_notes, '')), 2000), ''))));
  if p_outcome = 'reached' then
    perform private.leads_record_evidence(l, jsonb_build_object('name', l.name), 'contact', 'corroborated');
    l := private.leads_rescore(l.id);
  end if;
  if p_next_at is not null then perform private.leads_add_follow_up(l, p_next_at, p_next_reason); end if;
  return l;
end $$;

create function public.leads_set_status(p_lead_id uuid, p_status text, p_reason text default null) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare
  l public.leads_records := private.leads_open(p_lead_id);
  v_from text := l.status;
  v_reason text := private.leads_clean(p_reason, 300);
begin
  if l.status = 'ACCEPTED' then raise exception 'leads_already_accepted' using errcode = '22023'; end if;
  if p_status not in ('CONTACTED','QUALIFIED','DISQUALIFIED') then raise exception 'leads_status_invalid' using errcode = '22023'; end if;
  if p_status = l.status then return l; end if;
  if p_status = 'DISQUALIFIED' and v_reason is null then raise exception 'leads_reason_required' using errcode = '22023'; end if;
  if p_status = 'QUALIFIED' and l.first_contact_at is null then raise exception 'leads_contact_first' using errcode = '22023'; end if;
  if p_status = 'QUALIFIED' and l.phone is null and l.email is null then raise exception 'leads_contact_data_required' using errcode = '22023'; end if;
  update public.leads_records set status = p_status, status_reason = v_reason, handed_off_at = null, updated_at = now()
  where id = l.id returning * into l;
  if p_status = 'DISQUALIFIED' then
    update public.leads_tasks set status = 'cancelled', completed_at = now(), completed_by = auth.uid() where lead_id = l.id and status = 'pending';
  elsif v_from in ('HANDED_OFF','DISQUALIFIED') then -- closing cancelled the tasks, so reopening puts the lead back in the queue
    insert into public.leads_tasks (company_id, lead_id, kind, reason, priority, due_at)
    values (l.company_id, l.id, 'FOLLOW_UP', 'This lead was reopened.', 70, now());
  end if;
  perform private.leads_log(l, 'status.changed', jsonb_strip_nulls(jsonb_build_object('from', v_from, 'to', p_status, 'reason', v_reason)));
  return l;
end $$;

-- "I'm on it": one person at a time, for 30 minutes. A single UPDATE keeps it atomic.
create function public.leads_claim_task(p_task_id uuid) returns boolean
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare v_company uuid;
begin
  select company_id into v_company from public.leads_tasks where id = p_task_id;
  perform private.leads_require(v_company, 'leads.manage');
  update public.leads_tasks set lease_owner = auth.uid(), lease_until = now() + interval '30 minutes'
  where id = p_task_id and status = 'pending'
    and (lease_owner is null or lease_owner = auth.uid() or lease_until <= now());
  return found;
end $$;

create function public.leads_hand_off(p_lead_id uuid, p_notes text default null) returns public.leads_records
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare l public.leads_records := private.leads_open(p_lead_id);
begin
  if l.status <> 'QUALIFIED' then raise exception 'leads_not_qualified' using errcode = '22023'; end if;
  update public.leads_records set status = 'HANDED_OFF', handed_off_at = now(), updated_at = now(),
    handoff_notes = nullif(left(btrim(coalesce(p_notes, '')), 2000), '') where id = l.id returning * into l;
  update public.leads_tasks set status = 'cancelled', completed_at = now(), completed_by = auth.uid() where lead_id = l.id and status = 'pending';
  perform private.leads_log(l, 'lead.handed_off', jsonb_build_object('score', l.score, 'band', l.band));
  return l;
end $$;

create function public.leads_save_intake_form(p_company_id uuid, p_form_id uuid, p_label text, p_source text, p_active boolean) returns public.leads_intake_forms
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare f public.leads_intake_forms;
begin
  perform private.leads_require(p_company_id, 'leads.manage');
  if p_form_id is null then
    insert into public.leads_intake_forms (company_id, label, source, active, created_by)
    values (p_company_id, private.leads_clean(p_label, 80), p_source, coalesce(p_active, true), auth.uid()) returning * into f;
  else
    update public.leads_intake_forms set label = private.leads_clean(p_label, 80), source = p_source,
      active = coalesce(p_active, active), updated_at = now()
    where id = p_form_id and company_id = p_company_id returning * into f;
    if f.id is null then raise exception 'leads_form_not_found' using errcode = '22023'; end if;
  end if;
  return f;
end $$;

-- Pilot numbers for leads received in the period (issue #7).
create function public.leads_metrics(p_company_id uuid, p_from timestamptz, p_to timestamptz) returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog', 'public', 'private' as $$
begin
  perform private.leads_require(p_company_id, 'leads.read');
  return (
    with l as (select * from public.leads_records where company_id = p_company_id and created_at >= p_from and created_at < p_to)
    select jsonb_build_object(
      'received', count(*),
      'contacted', count(*) filter (where first_contact_at is not null),
      'qualified', count(*) filter (where status in ('QUALIFIED','HANDED_OFF','ACCEPTED')),
      'handed_off', count(*) filter (where status in ('HANDED_OFF','ACCEPTED')),
      'accepted', count(*) filter (where status = 'ACCEPTED'),
      'disqualified', count(*) filter (where status = 'DISQUALIFIED'),
      'median_minutes_to_contact', round((percentile_cont(0.5) within group (
        order by extract(epoch from first_contact_at - created_at) / 60))::numeric, 1),
      'by_source', (select coalesce(jsonb_agg(s order by s.received desc, s.source), '[]'::jsonb) from (
        select source, count(*) received, count(*) filter (where first_contact_at is not null) contacted,
          count(*) filter (where status in ('QUALIFIED','HANDED_OFF','ACCEPTED')) qualified
        from l group by source) s))
    from l);
end $$;

-- ---------------------------------------------------------------- Field CRM contract

create function public.leads_handoff_queue(p_company_id uuid)
returns table (lead_id uuid, lead_code text, name text, phone text, email text, service text, location text,
  source text, score integer, band text, notes text, handed_off_at timestamptz)
language plpgsql stable security definer set search_path to 'pg_catalog', 'public', 'private' as $$
begin
  perform private.leads_require(p_company_id, 'modules.field_crm.access');
  return query select l.id, l.lead_code, l.name, l.phone, l.email, l.service, l.location, l.source, l.score, l.band,
      l.handoff_notes, l.handed_off_at
    from public.leads_records l where l.company_id = p_company_id and l.status = 'HANDED_OFF' order by l.handed_off_at;
end $$;

create function public.leads_accept_handoff(p_lead_id uuid, p_opportunity_id uuid) returns void
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare l public.leads_records;
begin
  select * into l from public.leads_records where id = p_lead_id for update;
  perform private.leads_require(l.company_id, 'modules.field_crm.access');
  if p_opportunity_id is null then raise exception 'leads_opportunity_required' using errcode = '22023'; end if;
  if l.status = 'ACCEPTED' and l.opportunity_id = p_opportunity_id then return; end if;
  if l.status <> 'HANDED_OFF' then raise exception 'leads_not_waiting_for_crm' using errcode = '22023'; end if;
  update public.leads_records set status = 'ACCEPTED', opportunity_id = p_opportunity_id, accepted_at = now(), updated_at = now() where id = l.id;
  perform private.leads_log(l, 'lead.accepted_by_crm', jsonb_build_object('opportunity_id', p_opportunity_id));
end $$;

-- ---------------------------------------------------------------- public intake form

create function public.leads_public_form(p_key text) returns jsonb
language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select jsonb_build_object('company', c.display_name)
  from public.leads_intake_forms f join public.companies c on c.id = f.company_id
  where f.public_key = p_key and f.active and c.status = 'active'
$$;

-- Anyone with the form link may send a request. Always answers the same, so it never
-- tells a stranger whether a person is already registered.
create function public.leads_public_submit(p_key text, p_lead jsonb) returns boolean
language plpgsql security definer set search_path to 'pg_catalog', 'public', 'private' as $$
declare
  f public.leads_intake_forms;
  v_headers jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_ip text := coalesce(v_headers->>'cf-connecting-ip', split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1), '');
begin
  select i.* into f from public.leads_intake_forms i join public.companies c on c.id = i.company_id
  where i.public_key = p_key and i.active and c.status = 'active';
  if f.id is null then raise exception 'leads_form_not_available' using errcode = '22023'; end if;
  if octet_length(p_lead::text) > 16000 then raise exception 'leads_request_too_large' using errcode = '22023'; end if;
  if not public.connect_check_public_rate_limit('leads_form_ip', md5(f.id::text || '|' || v_ip), 5, 600)
    or not public.connect_check_public_rate_limit('leads_form', md5(f.id::text), 60, 3600) then
    raise exception 'leads_too_many_requests' using errcode = '22023'; end if;
  if coalesce(p_lead->>'website', '') <> '' then return true; end if; -- hidden field only bots fill in
  if private.leads_phone(p_lead->>'phone') is null and private.leads_clean(p_lead->>'email', 254) is null then
    raise exception 'leads_contact_data_required' using errcode = '22023'; end if;
  perform private.leads_ingest(f.company_id, p_lead, f.source, f.id, 'candidate');
  return true;
end $$;

-- ---------------------------------------------------------------- who may call what

revoke all on function
  private.leads_require(uuid, text), private.leads_clean(text, integer), private.leads_phone(text),
  private.leads_log(public.leads_records, text, jsonb), private.leads_rescore(uuid),
  private.leads_record_evidence(public.leads_records, jsonb, text, text),
  private.leads_ingest(uuid, jsonb, text, uuid, text), private.leads_open(uuid),
  private.leads_add_follow_up(public.leads_records, timestamptz, text),
  public.leads_my_companies(), public.leads_create(uuid, jsonb), public.leads_update(uuid, jsonb),
  public.leads_schedule_follow_up(uuid, timestamptz, text),
  public.leads_log_contact(uuid, text, text, text, timestamptz, text),
  public.leads_set_status(uuid, text, text), public.leads_claim_task(uuid), public.leads_hand_off(uuid, text),
  public.leads_save_intake_form(uuid, uuid, text, text, boolean),
  public.leads_metrics(uuid, timestamptz, timestamptz),
  public.leads_handoff_queue(uuid), public.leads_accept_handoff(uuid, uuid),
  public.leads_public_form(text), public.leads_public_submit(text, jsonb)
from public, anon, authenticated;

grant execute on function
  public.leads_my_companies(), public.leads_create(uuid, jsonb), public.leads_update(uuid, jsonb),
  public.leads_schedule_follow_up(uuid, timestamptz, text),
  public.leads_log_contact(uuid, text, text, text, timestamptz, text),
  public.leads_set_status(uuid, text, text), public.leads_claim_task(uuid), public.leads_hand_off(uuid, text),
  public.leads_save_intake_form(uuid, uuid, text, text, boolean),
  public.leads_metrics(uuid, timestamptz, timestamptz),
  public.leads_handoff_queue(uuid), public.leads_accept_handoff(uuid, uuid)
to authenticated;
grant execute on function public.leads_public_form(text), public.leads_public_submit(text, jsonb) to anon, authenticated;
