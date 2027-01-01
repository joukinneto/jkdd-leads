-- Run after foundation_stub.sql and the migrations. Any failed check stops psql with an error.
\set ON_ERROR_STOP on
create function public.t_ok(p boolean, m text) returns void language plpgsql as $$ begin if p is not true then raise exception 'FAILED: %', m; end if; raise notice 'ok - %', m; end $$;
create function public.t_err(q text, want text, m text) returns void language plpgsql as $$ begin
  begin execute q; exception when others then
    if sqlerrm like '%' || want || '%' then raise notice 'ok - %', m; return; end if;
    raise exception 'FAILED: % (got: %)', m, sqlerrm; end;
  raise exception 'FAILED: % (no error)', m; end $$;
grant all on schema public to authenticated, anon;
\set A '''00000000-0000-0000-0000-0000000000a1'''
\set B '''00000000-0000-0000-0000-0000000000b1'''

set role authenticated;
set test.uid = '00000000-0000-0000-0000-00000000aaaa';

select public.leads_create(:A, '{"name":" Maria  Test ","phone":"(561) 555-0101","email":"Maria@Example.com","service":"Doors","location":"Boca Raton, FL","urgency":"now","budget":"clear","source":"referral"}') as r \gset
select (:'r'::jsonb->>'lead_id') as lead \gset
select public.t_ok((select lead_code='LEAD-001' and name='Maria Test' and phone='5615550101' and email='maria@example.com' and score=100 and band='HOT' and status='NEW' from leads_records where id=:'lead'), 'creates a normalized, scored and numbered lead');
select public.t_ok((select count(*)=1 from leads_tasks where lead_id=:'lead' and kind='FIRST_CONTACT' and status='pending'), 'new lead gets a first contact task');
select public.t_ok((public.leads_create(:A, '{"name":"M. Test","phone":"+1 561-555-0101"}')->>'duplicate')::boolean, 'same phone in another format is a duplicate');
select public.t_ok((public.leads_create(:A, '{"name":"M. Test","email":"MARIA@example.com"}')->>'lead_id')=:'lead', 'same email returns the same lead');
select public.t_ok((select count(*)=1 from leads_records) and (select count(*)=2 from leads_events where event_type='lead.duplicate_detected'), 'duplicates leave only history');
select public.t_err(format('select leads_create(%L, %L)', :A, '{"name":" "}'), 'leads_name_required', 'name is required');
select public.t_err(format('select leads_create(%L, %L)', :A, '{"name":"X","email":"nope"}'), 'leads_email_invalid', 'bad email is refused');

select public.t_ok((public.leads_create(:A, '{"name":"No Contact","location":"Miami"}')->>'lead_id') is not null, 'lead without contact data is accepted');
select public.t_ok((public.leads_create(:A, '{"name":"no contact","location":"MIAMI"}')->>'duplicate')::boolean, 'name + location is the last duplicate rule');
select id as poor from leads_records where name='No Contact' \gset
select public.t_ok((select score=20 and band='LOW' from leads_records where id=:'poor'), 'score counts only what is known');
select public.t_err(format('select leads_update(%L, %L)', :'poor', '{"phone":"5615550101"}'), 'leads_contact_in_use', 'phone of another lead is refused');
select public.t_ok((select score=62 and band='WARM' from leads_update(:'poor', '{"service":"Trim","urgency":"30d"}')), 'update rescores');

select public.t_err(format('select leads_set_status(%L, %L)', :'lead', 'QUALIFIED'), 'leads_contact_first', 'cannot qualify before contact');
select public.t_err(format('select leads_hand_off(%L)', :'lead'), 'leads_not_qualified', 'cannot hand off before qualifying');
select id as task from leads_tasks where lead_id=:'lead' \gset
select public.t_ok(public.leads_claim_task(:'task'), 'first person claims the task');
set test.uid = '00000000-0000-0000-0000-00000000aaab';
select public.t_ok(not public.leads_claim_task(:'task'), 'second person cannot claim an active task');
set test.uid = '00000000-0000-0000-0000-00000000aaaa';
select public.t_err(format('select leads_log_contact(%L,%L,%L,null,now(),%L)', :'lead','phone','reached',' '), 'leads_follow_up_needs_date_and_reason', 'follow-up needs a reason');
select public.t_ok((select status='CONTACTED' and first_contact_at is not null from leads_log_contact(:'lead','phone','no_answer','Will retry', now()+interval '1 day','Call again')), 'contact is recorded');
select public.t_ok((select count(*) filter (where status='completed')=1 and count(*) filter (where status='pending' and kind='FOLLOW_UP')=1 from leads_tasks where lead_id=:'lead'), 'due task finishes and the follow-up opens');
select public.t_err(format('select leads_set_status(%L, %L)', :'poor', 'DISQUALIFIED'), 'leads_reason_required', 'disqualifying needs a reason');
select public.t_ok((select status='QUALIFIED' from leads_set_status(:'lead','QUALIFIED')), 'qualifies after contact');
select public.t_ok((select status='HANDED_OFF' from leads_hand_off(:'lead','Wants a visit')), 'hands off to CRM');
select public.t_ok((select count(*)=0 from leads_tasks where lead_id=:'lead' and status='pending'), 'handoff closes the queue');
select public.t_ok((select status='QUALIFIED' and handed_off_at is null from leads_set_status(:'lead','QUALIFIED')), 'takes the lead back before the CRM accepts');
select public.t_ok((select count(*)=1 from leads_tasks where lead_id=:'lead' and status='pending' and reason='This lead was reopened.'), 'a reopened lead returns to the queue');
select public.leads_hand_off(:'lead','Wants a visit');
select public.t_ok((select count(*)=1 and min(notes)='Wants a visit' from leads_handoff_queue(:A)), 'CRM sees the handed off lead');
select public.leads_accept_handoff(:'lead','00000000-0000-0000-0000-00000000c001');
select public.leads_accept_handoff(:'lead','00000000-0000-0000-0000-00000000c001');
select public.t_err(format('select leads_accept_handoff(%L,%L)', :'lead','00000000-0000-0000-0000-00000000c002'), 'leads_not_waiting_for_crm', 'a second opportunity is refused');
select public.t_err(format('select leads_update(%L, %L)', :'lead', '{"name":"Z"}'), 'leads_already_handed_off', 'accepted lead is read only');
select public.t_ok((select (m->>'received')::int=2 and (m->>'contacted')::int=1 and (m->>'accepted')::int=1 and m->'by_source' @> '[{"source":"referral","received":1}]' from leads_metrics(:A, now()-interval '1 day', now()+interval '1 day') m), 'metrics match');

-- access
select public.t_ok((select count(*)=1 and bool_and(can_manage) from leads_my_companies()), 'an admin sees only their own company');
select public.t_err('insert into leads_records(company_id) values (null)', 'permission denied', 'direct writes are refused');
select public.t_err('update leads_events set payload=''{}''', 'permission denied', 'history cannot be edited');
select public.t_err('select private.leads_rescore(null)', 'permission denied', 'internals cannot be called');
set test.uid = '00000000-0000-0000-0000-00000000aaac';
select public.t_ok((select count(*)=0 from leads_records), 'a worker sees no leads');
select public.t_ok((select count(*)=0 from leads_my_companies()), 'a worker has no company in Leads');
select public.t_err(format('select leads_create(%L, %L)', :A, '{"name":"X"}'), 'leads_not_allowed', 'a worker cannot create leads');
set test.uid = '00000000-0000-0000-0000-00000000bbbb';
select public.t_ok((select count(*)=0 from leads_records) and (select count(*)=0 from leads_events) and (select count(*)=0 from leads_evidence) and (select count(*)=0 from leads_tasks), 'another company sees nothing');
select public.t_err(format('select leads_log_contact(%L,%L,%L)', :'poor','phone','reached'), 'leads_not_allowed', 'another company cannot change a lead');
select public.t_err(format('select leads_handoff_queue(%L)', :A), 'leads_not_allowed', 'another company cannot read the handoff queue');
select public.t_err(format('select leads_metrics(%L,now(),now())', :A), 'leads_not_allowed', 'another company cannot read metrics');
select public.t_err(format('select leads_hand_off(%L)', '00000000-0000-0000-0000-00000000dead'), 'leads_not_allowed', 'unknown lead is refused');

-- public form
set test.uid = '00000000-0000-0000-0000-00000000aaaa';
select public_key as key, id as form from leads_save_intake_form(:A, null, 'Main website', 'website', true) \gset
set test.uid = '';
set role anon;
select public.t_ok(public.leads_public_form(:'key') = '{"company":"Company A"}', 'the form shows only the company name');
select public.t_ok(public.leads_public_submit(:'key', '{"name":"Web Person","email":"web@example.com","service":"Kitchen","source":"manual"}'), 'the public form creates a lead');
select public.t_ok(public.leads_public_submit(:'key', '{"name":"Web Person","email":"web@example.com"}'), 'a repeated request gets the same answer');
select public.t_ok(public.leads_public_submit(:'key', '{"name":"Bot","email":"bot@example.com","website":"http://spam"}'), 'a bot is ignored quietly');
select public.t_err(format('select leads_public_submit(%L,%L)', :'key', '{"name":"No way back"}'), 'leads_contact_data_required', 'the public form needs phone or email');
select public.t_err('select * from leads_records', 'permission denied', 'visitors cannot read leads');
select public.t_err(format('select leads_create(%L, %L)', :A, '{"name":"X"}'), 'permission denied', 'visitors cannot use staff functions');
select public.t_err(format('select leads_public_submit(%L,%L)', 'wrong', '{}'), 'leads_form_not_available', 'an unknown form is refused');
select public.leads_public_submit(:'key', '{"name":"W5","website":"x"}');
select public.leads_public_submit(:'key', '{"name":"W5","website":"x"}');
select public.t_err(format('select leads_public_submit(%L,%L)', :'key', '{"name":"W6","phone":"5615550999"}'), 'leads_too_many_requests', 'too many requests are refused');
reset role;
select public.t_ok((select count(*)=1 and min(source)='website' and min(score)=35 from leads_records where intake_form_id=:'form'), 'form lead keeps the form source and unverified data earns no evidence points');
set role authenticated; set test.uid = '00000000-0000-0000-0000-00000000aaaa';
select public.leads_save_intake_form(:A, :'form', 'Main website', 'website', false);
set role anon;
select public.t_ok(public.leads_public_form(:'key') is null, 'a closed form is not available');
reset role;
\echo ALL_SQL_TESTS_PASS
