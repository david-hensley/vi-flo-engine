// VI-FLO engine mail - a Cloudflare Worker for engine@vi-flo.org
//
// JavaScript because Cloudflare Workers run nothing else; kept to the glue.
// Set up and changed by hand in Cloudflare's dashboard - see README.md here.
//
// Two things:
//
//   1. At 7:45 am Monday and Wednesday (Virgin Islands time), asks GitHub
//      whether the weekly job is outstanding - no full run has succeeded in
//      the last 4 days, and none is going - and if so emails the recipients,
//      who can start it by answering "run weekly". GitHub may start its own
//      scheduled runs late, or never; this timer is Cloudflare's, and keeps
//      its time.
//
//   2. Reads every email to engine@vi-flo.org. One from a recipient, whose
//      subject or a line of its own says "run weekly" - any capitals - starts
//      the job, as the Run workflow button does. Anything else is forwarded
//      to FORWARD_TO, as engine@ always was.
//
// Settings, in the Worker's Settings > Variables and Secrets:
//   GITHUB_TOKEN            secret: fine-grained, vi-flo-engine only, Actions read and write
//   CLOUDFLARE_EMAIL_TOKEN  secret: the engine's email token
//   CLOUDFLARE_ACCOUNT_ID   text
//   VI_FLO_EMAIL_TO         text: the recipients, separated by ;
//   FORWARD_TO              text: where other mail to engine@ goes
//
// Its rule - 4 days, full runs only - is tools/actions/job_due.R's. Change one,
// change both.

const REPO = "david-hensley/vi-flo-engine";
const WORKFLOW = "weekly-job.yml";
const DUE_DAYS = 4;
const FROM = "VI-FLO Engine <engine@vi-flo.org>";
const COMMANDS = { "run weekly": "weekly" };

async function github(env, path, init = {}) {
  const r = await fetch(`https://api.github.com/repos/${REPO}${path}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${env.GITHUB_TOKEN}`,
      Accept: "application/vnd.github+json",
      "User-Agent": "vi-flo-engine-mail",
      ...(init.headers || {}),
    },
  });
  if (!r.ok && r.status !== 204) throw new Error(`GitHub answered ${r.status} for ${path}`);
  return r.status === 204 ? null : r.json();
}

// Outstanding: nothing going, and no full run - its job ran, not a check -
// succeeded within DUE_DAYS
async function outstanding(env) {
  const since = new Date(Date.now() - (DUE_DAYS + 1) * 86400000).toISOString().slice(0, 10);
  const all = await github(env, `/actions/workflows/${WORKFLOW}/runs?per_page=100&created=%3E%3D${since}`);
  const runs = all.workflow_runs || [];
  if (runs.some((r) => r.status === "queued" || r.status === "in_progress")) return { due: false, last: null };
  const cutoff = Date.now() - DUE_DAYS * 86400000;
  let last = null;
  for (const r of runs) {
    if (r.conclusion !== "success" || /check only/i.test(r.display_title || "")) continue;
    const jobs = (await github(env, `/actions/runs/${r.id}/jobs`)).jobs || [];
    if (!jobs.some((j) => j.name === "run" && j.conclusion === "success")) continue;
    const t = Date.parse(r.created_at);
    if (last === null || t > last) last = t;
  }
  return { due: last === null || last < cutoff, last };
}

function recipients(env) {
  return (env.VI_FLO_EMAIL_TO || "").split(";").map((s) => s.trim().toLowerCase()).filter(Boolean);
}

async function send(env, subject, text) {
  const html = `<div style="font-family:Helvetica,Arial,sans-serif;max-width:560px;margin:0 auto;">
<div style="background:#0f2a44;color:#fff;padding:18px 24px;font-size:22px;font-weight:bold;">VI<span style="color:#f2a900;">&rarr;</span>FLO</div>
<div style="padding:18px 24px;font-size:15px;line-height:1.5;">${text.split("\n\n").map((p) => `<p>${p.replace(/&/g, "&amp;").replace(/</g, "&lt;")}</p>`).join("")}</div></div>`;
  const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${env.CLOUDFLARE_ACCOUNT_ID}/email/sending/send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${env.CLOUDFLARE_EMAIL_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: FROM, to: recipients(env), subject, html, text }),
  });
  if (!r.ok) throw new Error(`Cloudflare answered ${r.status}: ${(await r.text()).slice(0, 200)}`);
}

function when(t) {
  return new Date(t).toLocaleString("en-US", { timeZone: "America/St_Thomas", weekday: "long", day: "numeric", month: "long", hour: "numeric", minute: "2-digit" });
}

// The command in an email: its subject, or a line of the body that is only
// the command. Lines quoted from an earlier email - after "From:" or "On ...
// wrote:", or starting ">" - are not read, so a reply to the alert, which
// names the command in a sentence, starts nothing by being a reply
function command(subject, body) {
  const clean = (s) => s.toLowerCase().replace(/^(re|fw|fwd):\s*/g, "").replace(/[.!\s]+$/g, "").trim();
  if (COMMANDS[clean(subject || "")]) return COMMANDS[clean(subject)];
  for (const line of body.split(/\r?\n/)) {
    if (/^\s*>/.test(line) || /^\s*(from:|-----|_____|on .+ wrote:)/i.test(line)) break;
    const c = COMMANDS[clean(line)];
    if (c) return c;
  }
  return null;
}

// The first plain-text part of a message, near enough for a command
function plainText(raw) {
  const parts = raw.split(/\r?\n--[^\r\n]+\r?\n/);
  for (const p of parts) {
    const split = p.search(/\r?\n\r?\n/);
    if (split < 0) continue;
    const head = p.slice(0, split);
    if (/content-type:\s*text\/plain/i.test(head) || parts.length === 1) {
      let body = p.slice(split).trim();
      if (/quoted-printable/i.test(head)) body = body.replace(/=\r?\n/g, "").replace(/=([0-9A-F]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16)));
      if (/base64/i.test(head)) { try { body = atob(body.replace(/\s+/g, "")); } catch (e) { /* leave it */ } }
      return body;
    }
  }
  return "";
}

async function handleEmail(message, env) {
  const sender = (message.headers.get("from") || message.from || "").toLowerCase();
  const address = (sender.match(/<([^>]+)>/) || [null, sender])[1].trim();
  const raw = await new Response(message.raw).text();
  const what = command(message.headers.get("subject"), plainText(raw));

  if (!what) {
    await message.forward(env.FORWARD_TO);
    return;
  }
  const auth = (message.headers.get("authentication-results") || "").toLowerCase();
  const known = recipients(env).includes(address);
  const genuine = /dmarc=pass/.test(auth) || /dkim=pass/.test(auth);
  if (!known || !genuine) {
    // Not acted on; it still reaches a person, who can see why
    await message.forward(env.FORWARD_TO);
    return;
  }
  await github(env, `/actions/workflows/${WORKFLOW}/dispatches`, {
    method: "POST",
    body: JSON.stringify({ ref: "main", inputs: { check_only: false } }),
  });
  await send(env, "VI-FLO weekly job started",
    `The weekly job was started at ${when(Date.now())}, as ${address} asked. The usual report follows when it finishes - usually within half an hour.`);
}

export default {
  async scheduled(event, env, ctx) {
    const o = await outstanding(env);
    if (!o.due) return;
    const since = o.last ? `The last full run was ${when(o.last)}.` : `No full run has succeeded in the last ${DUE_DAYS} days.`;
    const wednesday = new Date().getUTCDay() === 3;
    await send(env,
      wednesday ? "VI-FLO weekly job still has not run" : "VI-FLO weekly job did not run this morning",
      `${wednesday ? "A reminder: the weekly job has still not run this week." : "GitHub did not start the weekly job overnight."} ${since}\n\n` +
      `To start it, answer this email - or send a new one to engine@vi-flo.org - with the words run weekly as its subject or on a line of their own. The usual report follows when it finishes.\n\n` +
      `Or press Run workflow on the repository's Actions page, or on your phone through the GitHub app.`);
  },

  // Whatever goes wrong, the email still reaches a person
  async email(message, env, ctx) {
    try {
      await handleEmail(message, env);
    } catch (e) {
      console.error(e);
      try { await message.forward(env.FORWARD_TO); } catch (e2) { console.error(e2); }
    }
  },
};
