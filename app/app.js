import { html } from "./html.js";
import { t, known, language, setLanguage, dateTime } from "./i18n.js";

const cfg = window.JKDD_LEADS_CONFIG;
const db = window.supabase.createClient(cfg.url, cfg.key, { auth: { storageKey: "jkdd-leads.auth", detectSessionInUrl: false } });
const COMPANY_KEY = "jkdd-leads.company";
const root = document.getElementById("app");
const STATUS = { NEW: "New", CONTACTED: "Contacted", QUALIFIED: "Qualified", HANDED_OFF: "Sent to CRM", ACCEPTED: "In CRM", DISQUALIFIED: "Not a fit" };
const BAND = { HOT: "Hot", WARM: "Warm", NURTURE: "Nurture", LOW: "Low" };
const SOURCE = { manual: "Typed by the team", phone: "Phone call", website: "Website", google: "Google", social: "Social media", referral: "Referral", connect: "JKDD Connect", other: "Other" };
const URGENCY = { now: "Now", "30d": "Within 30 days", later: "Later", unknown: "Not known" };
const BUDGET = { clear: "Budget is clear", unknown: "Not known" };
const CHANNEL = { phone: "Phone call", text: "Text", whatsapp: "WhatsApp", email: "Email", in_person: "In person" };
const OUTCOME = { reached: "Talked to them", no_answer: "No answer", left_message: "Left a message" };
const EVENT = { "lead.created": "Lead created", "lead.duplicate_detected": "Asked again", "lead.updated": "Details changed", "follow_up.scheduled": "Next contact scheduled",
  "contact.logged": "Contact recorded", "status.changed": "Status changed", "lead.handed_off": "Sent to CRM", "lead.accepted_by_crm": "Accepted by Field CRM" };
const MENU = [["today", "Today"], ["leads", "Leads"], ["results", "Results"], ["forms", "Forms"], ["settings", "Settings"]];
const CLOSED = ["HANDED_OFF", "ACCEPTED", "DISQUALIFIED"];

const state = { user: null, companies: [], company: null, search: "", filter: "open", days: "30" };
let drawing = 0;

const phone = (v) => v && v.length === 10 ? `(${v.slice(0, 3)}) ${v.slice(3, 6)}-${v.slice(6)}` : v || "";
const options = (map, selected) => Object.entries(map).map(([k, v]) => html`<option value="${k}" ${k === selected ? html`selected` : ""}>${t(v)}</option>`);
const bandPill = (l) => html`<span class="pill ${l.band}">${t(BAND[l.band])} ${l.score}</span>`;
const show = (content) => { root.innerHTML = content; };

function toast(text) {
  const el = document.getElementById("toast");
  el.textContent = text; el.classList.add("on");
  clearTimeout(toast.timer); toast.timer = setTimeout(() => el.classList.remove("on"), 4000);
}
const explain = (error) => { const code = String(error?.message || "").trim(); return known(code) ? t(code) : t("Something went wrong. Nothing was saved."); };
async function call(name, args) { const { data, error } = await db.rpc(name, args); if (error) throw error; return data; }
async function read(query) { const { data, error } = await query; if (error) throw error; return data; }

// ------------------------------------------------------------------ session

async function start() {
  const { data } = await db.auth.getSession();
  state.user = data.session?.user || null;
  if (!state.user) return login();
  show(html`<p class="login muted">${t("Loading…")}</p>`);
  try {
    state.companies = await call("leads_my_companies");
  } catch (error) { return failed(start); }
  const saved = localStorage.getItem(COMPANY_KEY);
  state.company = state.companies.find((c) => c.company_id === saved) || state.companies[0] || null;
  if (!state.company) return show(html`<div class="login card"><h1>JKDD Leads</h1><p>${t("Your account has no access to JKDD Leads.")}</p><p class="muted">${t("Ask a company administrator to give you access.")}</p><button class="btn" data-do="signout">${t("Sign out")}</button></div>`);
  draw();
}
function failed(again) {
  show(html`<div class="login card"><p>${t("Could not load your leads.")}</p><button class="btn primary" id="again">${t("Try again")}</button><button class="btn" data-do="signout">${t("Sign out")}</button></div>`);
  document.getElementById("again").onclick = again;
}
function login(message) {
  show(html`<form class="login card" data-form="login"><h1>JKDD Leads</h1><p class="muted">${t("Use the same email and password as JKDD Field.")}</p>
    <label>${t("Email")}<input name="email" type="email" autocomplete="username" required></label>
    <label>${t("Password")}<input name="password" type="password" autocomplete="current-password" required></label>
    ${message ? html`<p class="error" role="alert">${message}</p>` : ""}<button class="btn primary">${t("Sign in")}</button></form>`);
}

// ------------------------------------------------------------------ pages

const route = () => location.hash.replace(/^#\/?/, "").split("/");
const go = (path) => { if (location.hash === "#/" + path) draw(); else location.hash = "#/" + path; };
const head = (title, extra) => html`<div class="head"><div><h1>${title}</h1></div><div>${extra || ""}</div></div>`;
const newButton = () => state.company.can_manage ? html`<a class="btn primary" href="#/new">${t("New lead")}</a>` : "";

async function draw() {
  if (!state.company) return;
  const turn = ++drawing;
  const [name, id] = route();
  const page = PAGES[name] ? name : "today";
  const active = ["new", "lead"].includes(page) ? "leads" : page;
  let body;
  try { body = await PAGES[page](id); } catch (error) { if (turn === drawing) failed(draw); return; }
  if (turn !== drawing) return; // the person already moved to another page
  show(html`<div class="shell"><div class="side"><div class="brand">JKDD Leads <span class="tag">${cfg.environment}</span><small>${state.company.company_name}</small></div>
    <nav>${MENU.map(([key, label]) => html`<a href="#/${key}" ${key === active ? html`aria-current="page"` : ""}>${t(label)}</a>`)}</nav></div>
    <main>${!state.company.can_manage ? html`<p class="muted">${t("You can see the leads, but not change them.")}</p>` : ""}${body}</main></div>`);
}

const mine = (table) => db.from(table).select("*").eq("company_id", state.company.company_id);

const PAGES = {
  async today() {
    const tasks = await read(db.from("leads_tasks").select("*, lead:leads_records(id,name,phone,service,score,band)")
      .eq("company_id", state.company.company_id).eq("status", "pending").order("due_at", { ascending: true }).limit(300));
    const now = Date.now();
    const due = tasks.filter((x) => new Date(x.due_at) <= now).sort((a, b) => b.lead.score - a.lead.score || new Date(a.due_at) - new Date(b.due_at));
    const next = tasks.filter((x) => new Date(x.due_at) > now);
    const item = (x, isDue) => {
      const busy = x.lease_owner && new Date(x.lease_until) > now;
      const me = busy && x.lease_owner === state.user.id;
      return html`<li><div class="who"><a href="#/lead/${x.lead.id}">${x.lead.name}</a> ${bandPill(x.lead)}
        <div class="small">${[x.lead.service, t(x.reason)].filter(Boolean).join(" · ")}</div>
        <div class="muted small">${t(isDue ? "Waiting since" : "Due")} ${dateTime(x.due_at)}${busy ? " · " + t(me ? "You are on it" : "Someone is on it") : ""}</div></div>
        ${isDue && state.company.can_manage && !busy ? html`<button class="btn" data-do="claim" data-id="${x.id}" data-lead="${x.lead.id}">${t("I'm on it")}</button>` : ""}</li>`;
    };
    return html`${head(t("People to contact"), newButton())}
      <section class="card"><h2>${t("Due now")} (${due.length})</h2>${due.length ? html`<ul class="list">${due.map((x) => item(x, true))}</ul>` : html`<p class="muted">${t("Nobody is waiting for you right now.")}</p>`}</section>
      ${next.length ? html`<section class="card"><h2>${t("Coming up")} (${next.length})</h2><ul class="list">${next.map((x) => item(x, false))}</ul></section>` : ""}`;
  },

  async leads() {
    return html`${head(t("Leads"), newButton())}
      <form class="filters" data-form="search"><input name="q" type="search" value="${state.search}" placeholder="${t("Search by name, phone, email or service")}" aria-label="${t("Search by name, phone, email or service")}">
      <select name="status" aria-label="Status">${options({ open: "Open", all: "All", ...STATUS }, state.filter)}</select></form>
      <section class="card" id="found">${await foundLeads()}</section>`;
  },

  async new() { return html`${head(t("New lead"))}${leadForm({ source: "phone" }, "create")}`; },

  async lead(id) {
    const [l, events, tasks] = await Promise.all([
      read(mine("leads_records").eq("id", id).single()),
      read(db.from("leads_events").select("*").eq("lead_id", id).order("id", { ascending: false }).limit(100)),
      read(db.from("leads_tasks").select("*").eq("lead_id", id).eq("status", "pending").order("due_at", { ascending: true }))]);
    const open = !CLOSED.includes(l.status), edit = state.company.can_manage;
    const row = (label, value) => value ? html`<dt>${t(label)}</dt><dd>${value}</dd>` : "";
    return html`<p><a class="btn" href="#/leads">${t("Back")}</a></p>
      <div class="head"><div><h1>${l.name}</h1>${bandPill(l)} <span class="pill">${t(STATUS[l.status])}</span> <span class="muted small">${l.lead_code}</span></div>
      <div class="actions">${l.phone ? html`<a class="btn" href="tel:${l.phone}">${t("Call")}</a><a class="btn" href="sms:${l.phone}">${t("Text")}</a>` : ""}${l.email ? html`<a class="btn" href="mailto:${l.email}">${t("Email")}</a>` : ""}</div></div>
      ${l.status === "HANDED_OFF" ? html`<p class="card">${t("Waiting for Field CRM to accept.")}</p>` : l.status === "ACCEPTED" ? html`<p class="card">${t("Field CRM is taking care of this customer now.")}</p>` : ""}
      ${l.status === "DISQUALIFIED" ? html`<p class="card">${t("Reason")}: ${l.status_reason}</p>` : ""}
      <div class="two"><div>
        ${edit && open ? contactForm(l) : ""}
        <section class="card" id="details"><h2>${t("What they need")}</h2><dl>${row("Service", l.service)}${row("What they need", l.message)}${row("Location", l.location)}${row("When to start", t(URGENCY[l.urgency]))}${row("Budget", t(BUDGET[l.budget]))}
          ${row("Phone", phone(l.phone))}${row("Email", l.email)}${row("How they found us", t(SOURCE[l.source]))}${row("Received", dateTime(l.created_at))}${row("Notes for the CRM", l.handoff_notes)}</dl>
          ${edit && open ? html`<div class="actions"><button class="btn" data-do="edit">${t("Edit")}</button></div>` : ""}</section>
        ${edit && open ? html`<div id="editor" hidden>${leadForm(l, "update")}</div>` : ""}
      </div><div>
        ${edit ? nextStep(l) : ""}
        ${tasks.length ? html`<section class="card"><h2>${t("Coming up")}</h2>${tasks.map((x) => html`<p>${t(x.reason)}<br><span class="muted small">${dateTime(x.due_at)}${x.lease_owner && new Date(x.lease_until) > Date.now() ? " · " + t(x.lease_owner === state.user.id ? "You are on it" : "Someone is on it") : ""}</span></p>`)}</section>` : ""}
        <section class="card"><h2>${t("Why this score")}</h2><table><tbody>${l.score_reasons.map((r) => html`<tr><td>${t(r.key)}</td><td class="n">+${r.points}</td></tr>`)}</tbody></table></section>
        <section class="card"><h2>${t("History")}</h2><ul class="list">${events.map((e) => html`<li><div class="who"><b>${t(EVENT[e.event_type] || e.event_type)}</b><div class="small">${eventText(e)}</div><div class="muted small">${dateTime(e.occurred_at)}</div></div></li>`)}</ul></section>
      </div></div>`;
  },

  async results() {
    const to = new Date(), from = state.days === "year" ? new Date(to.getFullYear(), 0, 1) : new Date(to - Number(state.days) * 864e5);
    const m = await call("leads_metrics", { p_company_id: state.company.company_id, p_from: from.toISOString(), p_to: new Date(+to + 6e4).toISOString() });
    const share = (n) => m.received ? Math.round(100 * n / m.received) + "%" : "–";
    const steps = [["Received", m.received], ["Contacted", m.contacted], ["Qualified", m.qualified], ["Sent to CRM", m.handed_off], ["Accepted by CRM", m.accepted], ["Not a fit", m.disqualified]];
    const min = m.median_minutes_to_contact;
    return html`${head(t("Results"), html`<select data-change="days" aria-label="${t("Period")}">${options({ 30: "Last 30 days", 90: "Last 90 days", year: "This year" }, state.days)}</select>`)}
      <section class="card"><table><thead><tr><th>${t("Step")}</th><th class="n">${t("People")}</th><th class="n">${t("Share")}</th></tr></thead><tbody>${steps.map(([k, n]) => html`<tr><td>${t(k)}</td><td class="n">${n}</td><td class="n">${share(n)}</td></tr>`)}</tbody></table>
      <p>${min == null ? t("No first contact recorded in this period.") : html`${t("Half of the first contacts happened within")} <b>${min < 90 ? Math.max(1, Math.round(min)) + " min" : min < 2880 ? Math.round(min / 60) + " h" : Math.round(min / 1440) + " d"}</b>.`}</p></section>
      ${m.by_source.length ? html`<section class="card"><table><thead><tr><th>${t("Source")}</th><th class="n">${t("Received")}</th><th class="n">${t("Contacted")}</th><th class="n">${t("Qualified")}</th></tr></thead><tbody>${m.by_source.map((s) => html`<tr><td>${t(SOURCE[s.source])}</td><td class="n">${s.received}</td><td class="n">${s.contacted}</td><td class="n">${s.qualified}</td></tr>`)}</tbody></table></section>` : ""}
      <p class="muted small">${t("Estimates, won jobs and revenue are measured in Field CRM after the lead is accepted.")}</p>`;
  },

  async forms() {
    const forms = await read(mine("leads_intake_forms").order("created_at", { ascending: true }));
    const { manual, phone: _, ...sources } = SOURCE;
    return html`${head(t("Forms"))}<p>${t("Put this link on your website, Google profile or social media. Every request arrives here as a lead.")}</p>
      <section class="card">${forms.length ? html`<ul class="list">${forms.map((f) => html`<li><div class="who"><b>${f.label}</b> ${f.active ? "" : html`<span class="pill">${t("Off")}</span>`}<div class="muted small">${t(SOURCE[f.source])}</div>
        <div class="actions">${f.active ? html`<button class="btn" data-do="copy" data-key="${f.public_key}">${t("Copy link")}</button><a class="btn" target="_blank" rel="noopener" href="./request.html?form=${f.public_key}">${t("See the form")}</a>` : ""}
        ${state.company.can_manage ? html`<button class="btn" data-do="toggle" data-id="${f.id}" data-label="${f.label}" data-source="${f.source}" data-on="${f.active ? "" : "1"}">${t(f.active ? "Turn off" : "Turn on")}</button>` : ""}</div></div></li>`)}</ul>` : html`<p class="muted">${t("No form yet.")}</p>`}</section>
      ${state.company.can_manage ? html`<form class="card" data-form="intake"><div class="fields"><label>${t("Form name")}<input name="label" maxlength="80" required></label><label>${t("Source")}<select name="source">${options(sources, "website")}</select></label></div><p class="error" role="alert"></p><button class="btn primary">${t("Create form")}</button></form>` : ""}`;
  },

  async settings() {
    const old = browserLeads();
    return html`${head(t("Settings"))}<section class="card"><div class="fields">
      <label>${t("Language")}<select data-change="language">${options({ en: "English", pt: "Português", es: "Español" }, language())}</select></label>
      <label>${t("Company")}<select data-change="company">${state.companies.map((c) => html`<option value="${c.company_id}" ${c === state.company ? html`selected` : ""}>${c.company_name}</option>`)}</select></label></div>
      <p class="muted">${t("Signed in as")} ${state.user.email}</p><button class="btn" data-do="signout">${t("Sign out")}</button></section>
      ${old.length && state.company.can_manage ? html`<section class="card"><h2>${t("Leads saved only in this browser")} (${old.length})</h2><p>${old.map((l) => l.name).join(", ")}</p><button class="btn" data-do="import">${t("Bring them in")}</button></section>` : ""}
      <p><a href="./lab/index.html">${t("Practice area (sample data, this browser only)")}</a></p>`;
  }
};

async function foundLeads() {
  let q = mine("leads_records").order("created_at", { ascending: false }).limit(200);
  if (state.filter === "open") q = q.in("status", ["NEW", "CONTACTED", "QUALIFIED"]);
  else if (state.filter !== "all") q = q.eq("status", state.filter);
  const word = state.search.replace(/[%_,()"\\*]/g, " ").trim();
  const digits = word.replace(/\D/g, "");
  if (word) q = q.or([`name.ilike.*${word}*`, `email.ilike.*${word}*`, `service.ilike.*${word}*`, `lead_code.ilike.*${word}*`, ...(digits.length >= 3 ? [`phone.ilike.*${digits}*`] : [])].join(","));
  const rows = await read(q);
  return html`${rows.length ? html`<ul class="list">${rows.map((l) => html`<li><div class="who"><a href="#/lead/${l.id}">${l.name}</a>
      <div class="small">${[l.service, l.location].filter(Boolean).join(" · ")}</div><div class="muted small">${[l.lead_code, phone(l.phone) || l.email, t(SOURCE[l.source])].filter(Boolean).join(" · ")}</div></div>
      <div>${bandPill(l)} <span class="pill">${t(STATUS[l.status])}</span></div></li>`)}</ul>` : html`<p class="muted">${t(word ? "No lead matches this search." : "No leads here yet.")}</p>`}`;
}

function leadForm(l, mode) {
  return html`<form class="card" data-form="${mode}" data-id="${l.id || ""}"><div class="fields">
    <label>${t("Name")}<input name="name" maxlength="160" required value="${l.name}"></label>
    <label>${t("Phone")}<input name="phone" type="tel" value="${phone(l.phone)}"></label>
    <label>${t("Email")}<input name="email" type="email" value="${l.email}"></label>
    <label>${t("Service")}<input name="service" maxlength="160" value="${l.service}"></label>
    <label class="wide">${t("Location")}<input name="location" maxlength="200" value="${l.location}"></label>
    <label>${t("When to start")}<select name="urgency">${options(URGENCY, l.urgency || "unknown")}</select></label>
    <label>${t("Budget")}<select name="budget">${options(BUDGET, l.budget || "unknown")}</select></label>
    ${mode === "create" ? html`<label class="wide">${t("How they found us")}<select name="source">${options(SOURCE, l.source)}</select></label>` : ""}
    <label class="wide">${t("What they need")}<textarea name="message" rows="3" maxlength="4000">${l.message}</textarea></label></div>
    <p class="error" role="alert"></p><div class="actions"><button class="btn primary">${t(mode === "create" ? "Save lead" : "Save")}</button>${mode === "create" ? html`<a class="btn" href="#/leads">${t("Cancel")}</a>` : html`<button class="btn" type="button" data-do="edit">${t("Cancel")}</button>`}</div></form>`;
}
function contactForm(l) {
  return html`<form class="card" data-form="contact" data-id="${l.id}"><h2>${t("Record contact")}</h2><div class="fields">
    <label>${t("How")}<select name="channel">${options(CHANNEL)}</select></label><label>${t("What happened")}<select name="outcome">${options(OUTCOME)}</select></label>
    <label class="wide">${t("Notes")}<textarea name="notes" rows="2" maxlength="2000"></textarea></label>
    <label>${t("Next contact (optional)")}<input name="next" type="datetime-local"></label><label>${t("Reason for the next contact")}<input name="reason" maxlength="300"></label></div>
    <p class="error" role="alert"></p><div class="actions"><button class="btn primary">${t("Record contact")}</button></div></form>`;
}
function nextStep(l) {
  const status = (to, label) => html`<button class="btn" data-do="status" data-to="${to}" data-id="${l.id}">${t(label)}</button>`;
  if (l.status === "ACCEPTED") return "";
  if (l.status === "HANDED_OFF") return html`<section class="card">${status("QUALIFIED", "Take back from CRM")}</section>`;
  if (l.status === "DISQUALIFIED") return html`<section class="card">${status("CONTACTED", "Reopen")}</section>`;
  return html`<section class="card">${l.status === "QUALIFIED"
    ? html`<form data-form="handoff" data-id="${l.id}"><label>${t("Notes for the CRM")}<textarea name="notes" rows="3" maxlength="2000"></textarea></label><p class="error" role="alert"></p><button class="btn primary">${t("Send to CRM")}</button></form>`
    : l.first_contact_at ? html`<button class="btn primary" data-do="status" data-to="QUALIFIED" data-id="${l.id}">${t("Mark as qualified")}</button>` : html`<p class="muted">${t("Record a contact before qualifying.")}</p>`}
    <details class="small"><summary>${t("Not a fit")}</summary><form data-form="reject" data-id="${l.id}"><label>${t("Reason")}<input name="reason" maxlength="300" required></label><p class="error" role="alert"></p><button class="btn">${t("Not a fit")}</button></form></details></section>`;
}
function eventText(e) {
  const p = e.payload;
  if (e.event_type === "contact.logged") return [t(CHANNEL[p.channel]), t(OUTCOME[p.outcome]), p.notes].filter(Boolean).join(" · ");
  if (e.event_type === "follow_up.scheduled") return `${dateTime(p.due_at)} · ${p.reason}`;
  if (e.event_type === "status.changed") return [t(STATUS[p.from]) + " → " + t(STATUS[p.to]), p.reason].filter(Boolean).join(" · ");
  if (e.event_type === "lead.duplicate_detected") return [t(SOURCE[p.source]), p.service, p.message].filter(Boolean).join(" · ");
  if (e.event_type === "lead.created") return t(SOURCE[p.source]);
  return "";
}
// Leads typed in the old version, which kept them only in this browser. Samples have no p0Id.
function browserLeads() {
  try { return JSON.parse(localStorage.getItem("jkdd-leads.pages.preview.v1") || "[]").filter((l) => l.p0Id && l.name && !l.imported); } catch { return []; }
}

// ------------------------------------------------------------------ actions

const FORMS = {
  async login(f) {
    const { data, error } = await db.auth.signInWithPassword({ email: f.email.trim(), password: f.password });
    if (error) return login(t(error.status && error.status < 500 ? "Email or password is not correct." : "Could not load your leads."));
    state.user = data.user; await start();
  },
  async search(f) { // replaces only the list, so the person can keep typing
    state.search = f.q; state.filter = f.status;
    const turn = ++drawing, rows = await foundLeads();
    if (turn === drawing) document.getElementById("found").innerHTML = rows;
  },
  async create(f) {
    const r = await call("leads_create", { p_company_id: state.company.company_id, p_lead: f });
    toast(t(r.duplicate ? "This person was already registered. Opened the existing lead." : "Lead saved.")); go("lead/" + r.lead_id);
  },
  async update(f, id) { await call("leads_update", { p_lead_id: id, p_changes: f }); toast(t("Saved.")); await draw(); },
  async contact(f, id) {
    if (f.next && !f.reason.trim()) throw { text: t("Write the reason for the next contact.") };
    await call("leads_log_contact", { p_lead_id: id, p_channel: f.channel, p_outcome: f.outcome, p_notes: f.notes, p_next_at: f.next ? new Date(f.next).toISOString() : null, p_next_reason: f.reason || null });
    toast(t("Saved.")); await draw();
  },
  async handoff(f, id) { await call("leads_hand_off", { p_lead_id: id, p_notes: f.notes }); toast(t("Sent to CRM")); await draw(); },
  async reject(f, id) { await call("leads_set_status", { p_lead_id: id, p_status: "DISQUALIFIED", p_reason: f.reason }); toast(t("Saved.")); await draw(); },
  async intake(f) { await call("leads_save_intake_form", { p_company_id: state.company.company_id, p_form_id: null, p_label: f.label, p_source: f.source, p_active: true }); toast(t("Saved.")); await draw(); }
};
const ACTIONS = {
  async signout() { await db.auth.signOut({ scope: "local" }); state.user = null; state.company = null; drawing++; login(); },
  async claim(d) { const ok = await call("leads_claim_task", { p_task_id: d.id }); if (ok) return go("lead/" + d.lead); toast(t("Another person already took this one.")); await draw(); },
  edit() { const editor = document.getElementById("editor"), details = document.getElementById("details"); editor.hidden = !editor.hidden; details.hidden = !editor.hidden; },
  async status(d) { await call("leads_set_status", { p_lead_id: d.id, p_status: d.to }); toast(t("Saved.")); await draw(); },
  async copy(d) { await navigator.clipboard.writeText(new URL("./request.html?form=" + d.key, location.href).href); toast(t("Link copied.")); },
  async toggle(d) { await call("leads_save_intake_form", { p_company_id: state.company.company_id, p_form_id: d.id, p_label: d.label, p_source: d.source, p_active: Boolean(d.on) }); await draw(); },
  async import() {
    const KEY = "jkdd-leads.pages.preview.v1";
    for (const l of browserLeads()) {
      await call("leads_create", { p_company_id: state.company.company_id, p_lead: { name: l.name, phone: l.phone, email: l.email, service: l.service, location: l.location, urgency: l.urgency, budget: l.budget, source: "manual" } });
      localStorage.setItem(KEY, JSON.stringify(JSON.parse(localStorage.getItem(KEY)).map((x) => x.p0Id === l.p0Id ? { ...x, imported: true } : x)));
    }
    toast(t("Saved.")); go("leads");
  }
};
const CHANGES = {
  days(v) { state.days = v; draw(); },
  language(v) { setLanguage(v); draw(); },
  company(v) { localStorage.setItem(COMPANY_KEY, v); state.company = state.companies.find((c) => c.company_id === v); draw(); }
};

document.addEventListener("submit", async (event) => {
  const form = event.target.closest("[data-form]"); if (!form) return;
  event.preventDefault();
  const button = form.querySelector("button:not([type=button])"), error = form.querySelector(".error");
  if (button) { if (button.disabled) return; button.disabled = true; }
  if (error) error.textContent = "";
  try { await FORMS[form.dataset.form](Object.fromEntries(new FormData(form)), form.dataset.id); }
  catch (e) { if (error) error.textContent = e.text || explain(e); else toast(explain(e)); }
  finally { if (button) button.disabled = false; }
});
document.addEventListener("click", async (event) => {
  const button = event.target.closest("[data-do]"); if (!button || button.disabled) return;
  button.disabled = true;
  try { await ACTIONS[button.dataset.do](button.dataset); } catch (e) { toast(explain(e)); } finally { button.disabled = false; }
});
document.addEventListener("change", (event) => {
  const el = event.target;
  if (el.dataset.change) CHANGES[el.dataset.change](el.value);
  else if (el.name === "status" && el.form?.dataset.form === "search") el.form.requestSubmit();
});
window.addEventListener("hashchange", () => { window.scrollTo(0, 0); draw(); });
start();
