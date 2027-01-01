# JKDD Leads: status

Review date: 2027-01-01 · Environment: Development/Test · Production: untouched

| Capability | Status |
| --- | --- |
| Sign-in, company isolation, permissions | TESTED |
| Lead record, duplicate rule, score, history | TESTED |
| Contact queue with one owner at a time | TESTED |
| Public request form with limits against abuse | TESTED |
| Handoff to Field CRM (this side) | TESTED; the CRM side is a separate work item |
| Pilot results screen (issue #7) | TESTED; no real pilot data yet |
| Database migration in the shared Dev project | Not applied when this file was written |
| Automatic calls, messages, external AI | Not implemented, by design |

TESTED means the database and browser tests in this repository pass against a throwaway database.

## Release order

1. Apply `supabase/migrations/` to the Dev project.
2. Merge to `main`. GitHub Pages publishes the app by itself.

## Known limits

- The public form limits requests per visitor and per form, but has no captcha.
- The list shows the 200 most recent leads for the chosen filter; search covers all of them.
- `family-finance/index.html` belongs to another product and is still published with this site.
