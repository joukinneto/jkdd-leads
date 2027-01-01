import { html } from "./html.js";

const cfg = window.JKDD_LEADS_CONFIG;
const key = new URLSearchParams(location.search).get("form") || "";
const root = document.getElementById("request");
const MESSAGES = {
  leads_name_required: "Please write your name.", leads_email_invalid: "Please check your email.", leads_phone_invalid: "Please check your phone number.",
  leads_contact_data_required: "Please add a phone number or an email so we can reply.", leads_too_many_requests: "Too many requests right now. Please try again in a few minutes."
};
async function call(name, args) {
  const response = await fetch(`${cfg.url}/rest/v1/rpc/${name}`, { method: "POST", headers: { apikey: cfg.key, "content-type": "application/json" }, body: JSON.stringify(args) });
  const body = await response.json().catch(() => null);
  if (!response.ok) throw new Error(body?.message || "");
  return body;
}
const say = (text) => { root.innerHTML = html`<div class="request"><h1>${text}</h1></div>`; };

try {
  const form = await call("leads_public_form", { p_key: key });
  if (!form) say("This form is not available.");
  else {
    document.title = `Request an estimate | ${form.company}`;
    root.innerHTML = html`<form class="request"><h1>Request an estimate</h1><p class="muted">${form.company} will contact you about your project.</p><div class="fields">
      <label class="wide">Your name<input name="name" autocomplete="name" maxlength="160" required></label>
      <label>Phone<input name="phone" type="tel" autocomplete="tel" maxlength="30"></label><label>Email<input name="email" type="email" autocomplete="email" maxlength="254"></label>
      <label>What do you need?<input name="service" maxlength="160" placeholder="Doors, trim, kitchen…"></label><label>City or ZIP code<input name="location" maxlength="200"></label>
      <label class="wide">When would you like to start?<select name="urgency"><option value="unknown">Not sure yet</option><option value="now">As soon as possible</option><option value="30d">Within 30 days</option><option value="later">Later</option></select></label>
      <label class="wide">Tell us about the project<textarea name="message" rows="4" maxlength="4000"></textarea></label>
      <label class="hp" aria-hidden="true">Website<input name="website" tabindex="-1" autocomplete="off"></label></div>
      <p class="error" role="alert"></p><button class="btn primary">Send request</button></form>`;
    root.querySelector("form").addEventListener("submit", async (event) => {
      event.preventDefault();
      const button = root.querySelector("button"), error = root.querySelector(".error");
      button.disabled = true; error.textContent = "";
      try {
        await call("leads_public_submit", { p_key: key, p_lead: Object.fromEntries(new FormData(event.target)) });
        say("Thank you. Your request was sent.");
      } catch (e) { error.textContent = MESSAGES[e.message] || "Your request was not sent. Please try again."; button.disabled = false; }
    });
  }
} catch { say("This form could not be opened. Please try again."); }
