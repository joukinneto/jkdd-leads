# JKDD Leads → Field CRM handoff contract

Status: IMPLEMENTED in `supabase/migrations/`, agreed with the Field CRM work on 2027-01-01.

| Moment | Owner | Record |
| --- | --- | --- |
| Until a person is qualified | JKDD Leads | `public.leads_records` |
| From the opportunity on | Field CRM | the CRM opportunity, with `source_lead_id` |
| Customer registry | Field Control / Foundation | `public.clients` (neither product copies it) |

- `leads_handoff_queue(p_company_id)`: leads sent and not yet accepted.
- `leads_accept_handoff(p_lead_id, p_opportunity_id)`: closes the handoff. Call it in the same transaction that creates the opportunity. Repeating it with the same opportunity changes nothing; a different one is refused.
- Both need `modules.field_crm.access` in the company.
- Lead sources belong to JKDD Leads. The CRM only shows the `source` text.
- Estimates, won jobs and revenue are measured in Field CRM.
