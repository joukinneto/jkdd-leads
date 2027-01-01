// Real browser + real Postgres + PostgREST. Only the sign-in service is a stand-in.
// Needs: PG* variables, POSTGREST (path to the binary), playwright. Run supabase/tests/run.sh first.
const http = require("http"), fs = require("fs"), path = require("path"), crypto = require("crypto"), assert = require("assert");
const { spawn } = require("child_process");
const { chromium } = require("playwright");
process.on("unhandledRejection", (e) => { console.error(e); process.exit(1); });
const ROOT = path.join(__dirname, ".."), PORT = 4179, API = 4180, SECRET = "jkdd-leads-local-test-secret-0123456789";
const USERS = { "admin@test.local": "00000000-0000-0000-0000-00000000aaaa", "worker@test.local": "00000000-0000-0000-0000-00000000aaac", "other@test.local": "00000000-0000-0000-0000-00000000bbbb" };
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css" };
const b64 = (v) => Buffer.from(typeof v === "string" ? v : JSON.stringify(v)).toString("base64url");
const jwt = (sub) => { const body = b64({ alg: "HS256", typ: "JWT" }) + "." + b64({ sub, role: "authenticated", exp: Math.floor(Date.now() / 1000) + 3600 }); return body + "." + crypto.createHmac("sha256", SECRET).update(body).digest("base64url"); };

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://x");
  if (url.pathname === "/auth/v1/token") {
    let body = ""; req.on("data", (d) => body += d).on("end", () => {
      const { email, password } = JSON.parse(body), id = USERS[email];
      res.writeHead(id && password === "right" ? 200 : 400, { "content-type": "application/json" });
      res.end(JSON.stringify(id && password === "right" ? { access_token: jwt(id), token_type: "bearer", expires_in: 3600, refresh_token: "r", user: { id, email, aud: "authenticated" } } : { code: 400, error_code: "invalid_credentials", msg: "Invalid login credentials" }));
    }); return;
  }
  if (url.pathname.startsWith("/auth/")) { res.writeHead(204); return res.end(); }
  if (url.pathname.startsWith("/rest/v1/")) {
    const headers = { ...req.headers, host: "localhost" };
    if (!/^Bearer .+\..+\./.test(headers.authorization || "")) delete headers.authorization;
    const out = http.request({ port: API, host: "127.0.0.1", path: req.url.slice(8), method: req.method, headers }, (r) => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
    out.on("error", () => { res.writeHead(502); res.end(); }); return void req.pipe(out);
  }
  if (url.pathname === "/app/config.js") { res.writeHead(200, { "content-type": "text/javascript" }); return res.end(`window.JKDD_LEADS_CONFIG={environment:"Test",url:location.origin,key:"test"}`); }
  const file = path.join(ROOT, url.pathname === "/" ? "index.html" : url.pathname);
  if (!file.startsWith(ROOT) || !fs.existsSync(file)) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { "content-type": TYPES[path.extname(file)] || "application/octet-stream" }); fs.createReadStream(file).pipe(res);
});

(async () => {
  const api = spawn(process.env.POSTGREST, [], { stdio: "ignore", env: { ...process.env, PGRST_DB_URI: "postgres:///" + (process.env.LEADS_TEST_DB || "jkdd_leads_test") + "", PGRST_DB_SCHEMAS: "public", PGRST_DB_ANON_ROLE: "anon", PGRST_JWT_SECRET: SECRET, PGRST_SERVER_PORT: String(API), PGRST_SERVER_HOST: "127.0.0.1" } });
  server.listen(PORT);
  for (let i = 0; i < 50; i++) { try { if ((await fetch(`http://127.0.0.1:${API}/`)).ok) break; } catch {} await new Promise((r) => setTimeout(r, 200)); }
  const browser = await chromium.launch(), base = `http://localhost:${PORT}/`, errors = [];
  const shots = process.env.SHOTS; const shot = (p, n) => shots && p.screenshot({ path: path.join(shots, n + ".png"), fullPage: true });
  const open = async (options) => { const c = await browser.newContext(options); const p = await c.newPage(); p.setDefaultTimeout(8000); p.on("pageerror", (e) => errors.push(e.message)); p.on("console", (m) => m.type() === "error" && !/status of 40[03]/.test(m.text()) && errors.push(m.text())); return p; };
  const signIn = async (p, email, password = "right") => { await p.goto(base); await p.getByLabel("Email").fill(email); await p.getByLabel("Password").fill(password); await p.getByRole("button", { name: "Sign in" }).click(); };
  const step = (m) => console.log("ok - " + m);
  try {
    const p = await open({ viewport: { width: 1280, height: 850 }, deviceScaleFactor: shots ? 2 : 1 });
    await signIn(p, "admin@test.local", "wrong"); await p.getByText("Email or password is not correct.").waitFor(); step("wrong password is refused");
    await signIn(p, "admin@test.local"); await p.getByRole("heading", { name: "People to contact" }).waitFor(); step("signs in, English by default");

    await p.getByRole("link", { name: "New lead" }).click();
    await p.getByRole("textbox", { name: "Name", exact: true }).fill("Ana <b>Example</b>"); await p.getByRole("textbox", { name: "Phone", exact: true }).fill("(561) 555-0177"); await p.getByRole("textbox", { name: "Service", exact: true }).fill("Interior doors");
    await p.getByRole("textbox", { name: "Location", exact: true }).fill("Delray Beach, FL"); await p.locator("[name=urgency]").selectOption("now"); await p.getByRole("button", { name: "Save lead" }).click();
    await p.getByRole("heading", { name: "Ana <b>Example</b>" }).waitFor(); await p.getByText("Record a contact before qualifying.").waitFor(); step("creates a lead and never runs typed HTML");
    await p.goto(base + "#/new"); await p.getByRole("textbox", { name: "Name", exact: true }).fill("Ana again"); await p.getByRole("textbox", { name: "Phone", exact: true }).fill("1 561 555 0177"); await p.getByRole("button", { name: "Save lead" }).click();
    await p.getByText("This person was already registered.").waitFor(); await p.getByText("Asked again").waitFor(); step("same phone opens the existing lead");

    await p.goto(base + "#/today"); await p.getByRole("listitem").filter({ hasText: "Ana" }).getByRole("button", { name: "I'm on it" }).click();
    await p.getByLabel("Next contact (optional)").fill("2099-01-05T10:00"); await p.getByRole("button", { name: "Record contact" }).click();
    await p.getByText("Write the reason for the next contact.").waitFor(); await p.getByLabel("Reason for the next contact").fill("Confirm the visit"); await p.getByLabel("Notes", { exact: true }).fill("Wants six doors");
    await p.getByRole("button", { name: "Record contact" }).click(); await p.getByText("Wants six doors").waitFor(); step("records a contact and schedules the next one");
    await p.getByRole("button", { name: "Edit" }).click(); await p.locator("#editor").locator("[name=budget]").selectOption("clear"); await p.getByRole("button", { name: "Save", exact: true }).click(); await p.locator(".head").getByText("Hot 95").waitFor(); step("editing updates the score");
    await shot(p, "lead");
    await p.getByRole("button", { name: "Mark as qualified" }).click(); await p.getByLabel("Notes for the CRM").fill("Visit on Jan 5"); await p.getByRole("button", { name: "Send to CRM" }).click();
    await p.getByText("Waiting for Field CRM to accept.").waitFor(); step("qualifies and sends to CRM");

    await p.getByRole("link", { name: "Forms" }).click(); await p.getByLabel("Form name").fill("Company website"); await p.getByRole("button", { name: "Create form" }).click();
    const link = await p.getByRole("listitem").filter({ hasText: "Company website" }).getByRole("link", { name: "See the form" }).getAttribute("href");
    const v = await open({ viewport: { width: 390, height: 844 }, deviceScaleFactor: shots ? 2 : 1 }); await v.goto(new URL(link, base).href);
    await v.getByLabel("Your name").fill("Website Visitor"); await v.getByRole("button", { name: "Send request" }).click(); await v.getByText("Please add a phone number or an email").waitFor();
    await v.locator("[name=email]").fill("visitor@example.com"); await v.getByLabel("What do you need?").fill("Kitchen trim"); await shot(v, "request-phone"); await v.getByRole("button", { name: "Send request" }).click(); await v.getByText("Your request was sent.").waitFor();
    await p.goto(base + "#/today"); await p.getByText("Website Visitor").waitFor(); step("a website request arrives in the queue"); await shot(p, "today");

    await p.route("**/rest/v1/leads_records*", async (r) => { await new Promise((ok) => setTimeout(ok, 300)); await r.continue(); }); // a slow list must not erase what is being typed
    await p.getByRole("link", { name: "Leads", exact: true }).click(); await p.getByRole("searchbox").fill("kitchen trim"); await p.keyboard.press("Enter"); await p.waitForFunction(() => document.querySelectorAll("main li").length === 1); await p.getByText("Website Visitor").waitFor(); step("search finds by service");
    await p.locator("select[name=status]").selectOption("all"); await p.getByRole("searchbox").fill("555-0177"); await p.waitForTimeout(700); assert.equal(await p.getByRole("searchbox").inputValue(), "555-0177"); await p.keyboard.press("Enter"); await p.locator("main li").getByText("Sent to CRM").waitFor(); step("search finds by formatted phone, any status");
    await p.getByRole("searchbox").fill(""); await p.keyboard.press("Enter"); await p.getByText("Website Visitor").waitFor(); await shot(p, "leads");
    await p.getByRole("link", { name: "Results" }).click(); await p.getByRole("cell", { name: "Received" }).waitFor(); await shot(p, "results"); step("results load");
    await p.getByRole("link", { name: "Settings" }).click(); await p.getByLabel("Language").selectOption("pt"); await p.getByRole("link", { name: "Hoje" }).click(); await p.getByRole("heading", { name: "Pessoas para contatar" }).waitFor(); await p.reload(); await p.getByRole("heading", { name: "Pessoas para contatar" }).waitFor(); step("language and session survive a reload");

    const m = await open({ viewport: { width: 390, height: 844 }, deviceScaleFactor: shots ? 2 : 1 }); await signIn(m, "admin@test.local"); await m.getByText("Website Visitor").waitFor(); step("another device sees the same leads");
    for (const page of ["today", "leads", "results", "forms", "settings", "new"]) { await m.goto(base + "#/" + page); await m.locator("main h1").waitFor(); assert(await m.evaluate(() => document.documentElement.scrollWidth <= innerWidth), page + " overflows on a phone"); }
    await m.goto(base + "#/today"); await m.getByText("Website Visitor").waitFor(); await shot(m, "today-phone"); step("no page overflows on a phone");
    const o = await open(); await signIn(o, "other@test.local"); await o.getByText("Nobody is waiting for you right now.").waitFor(); await o.goto(base + "#/leads"); await o.getByText("No leads here yet.").waitFor(); step("another company sees none of them");
    const w = await open(); await signIn(w, "worker@test.local"); await w.getByText("Your account has no access to JKDD Leads.").waitFor(); step("a worker has no access");
    assert.deepEqual(errors, []); console.log("ALL_E2E_TESTS_PASS");
  } catch (e) { console.error(e, errors); process.exitCode = 1; for (const c of browser.contexts()) for (const pg of c.pages()) console.error("--- " + pg.url() + "\n" + (await pg.locator("body").innerText()).slice(0, 700)); }
  finally { await browser.close(); server.close(); api.kill(); }
})();
