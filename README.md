# JKDD Leads

Lead intake and follow-up for remodeling and construction companies: **capture → contact → qualify → send to Field CRM**.

[Open the Dev/Test app](https://joukinneto.github.io/jkdd-leads/) · [Status](STATUS.md) · [Handoff contract with Field CRM](docs/LEADS_CRM_HANDOFF_CONTRACT.md)

Environment: Development/Test. **Production is untouched.**

## What it does

- **Sign in** with the same account as JKDD Field. Each company sees only its own leads.
- **Today**: who has to be contacted now, best score first. "I'm on it" reserves a lead for one person for 30 minutes.
- **Leads**: one record per person. The same email or phone never creates a second lead.
- **Score** with reasons, by fixed rules (not machine learning).
- **Contacts and next contact**, always with a reason, and a history nobody can edit.
- **Forms**: a public link for the website, Google or social media. Each request arrives as a lead.
- **Send to CRM** once a person is qualified.
- **Results**: received, contacted, qualified, sent and accepted, by source, and time to first contact.
- English by default; Portuguese or Spanish when the person chooses it.

It never calls or messages anyone by itself.

## Layout

| Path | Content |
| --- | --- |
| `index.html`, `app/` | The app. Plain JavaScript, no build step. |
| `request.html` | Public request form. |
| `supabase/migrations/` | Tables, access rules and functions (prefix `leads_`). |
| `supabase/tests/`, `tests/e2e.cjs` | Database tests and browser tests. |
| `lab/`, `p0/` | Practice area with sample data, kept only in the browser. |
| `vendor/` | Supabase client library (MIT). |

The database is the shared JKDD Development/Test project. JKDD Leads reuses its companies, members, permissions (`leads.read`, `leads.manage`) and friendly numbers, and owns only the `leads_` tables.

## Tests

```bash
export PGHOST=localhost PGUSER=postgres
./supabase/tests/run.sh
POSTGREST=/path/to/postgrest node tests/e2e.cjs   # needs playwright
node p0/self-test.cjs && node p0/browser-adapter-self-test.cjs
```

See [AGENTS.md](AGENTS.md) before changing anything.
