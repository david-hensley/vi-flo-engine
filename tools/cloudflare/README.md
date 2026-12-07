# engine@vi-flo.org's Worker

`worker.js` is a Cloudflare Worker, `vi-flo-engine-mail`, that does two things
for the weekly job:

- **At 7:45 am Monday and Wednesday** (Virgin Islands time) it asks GitHub
  whether the job is outstanding - no full run has succeeded in the last 4
  days, and none is going - and if so emails the recipients. GitHub may start
  its own scheduled runs late or not at all; Cloudflare's timer keeps its time.
- **Every email to engine@vi-flo.org** passes through it. One from a recipient
  that says `run weekly` - as its subject, or on a line of its own, any
  capitals - starts the job, as the Run workflow button does, and a short
  email says so; the report follows as usual. Anything else is forwarded to
  David, as engine@ always was - and so is anything the Worker fails on, so
  no email to engine@ is lost.

A reply to the alert works, and so does a new email, from a phone or anywhere.
Only a recipient's address, with the email's own signature checked (DMARC or
DKIM), starts anything; any other `run weekly` is forwarded instead.

The Worker lives in Cloudflare, not here: this file is its copy of record.
Change it here, then paste it into the Worker's editor and deploy.

## Setting it up, once

1. **A GitHub token that can start the job.** GitHub > Settings > Developer
   settings > Fine-grained tokens > Generate: repository access
   `vi-flo-engine` only; permission **Actions: Read and write**. Copy it.
2. **The Worker.** Cloudflare > Workers & Pages > Create > Worker, named
   `vi-flo-engine-mail`; deploy, then **Edit code**, replace everything with
   `worker.js`, and deploy again.
3. **Its settings.** The Worker > Settings > Variables and Secrets:
   - `GITHUB_TOKEN`, secret: the token from step 1
   - `CLOUDFLARE_EMAIL_TOKEN`, secret: the engine's, from `api_tokens.csv`
   - `CLOUDFLARE_ACCOUNT_ID`, text: from `api_tokens.csv`
   - `VI_FLO_EMAIL_TO`, text: the recipients, separated by `;`
   - `FORWARD_TO`, text: `david.hensley@uvi.edu`
4. **Its timer.** The Worker > Settings > Trigger events > Cron triggers >
   Cron expression: add `45 11 * * MON` and `45 11 * * WED` - 11:45 UTC,
   7:45 am in the Virgin Islands. Use the day names: Cloudflare counts
   weekdays from 1 = Sunday, so `1` would be Sunday
5. **Its mail.** Cloudflare > vi-flo.org > Email > Email Routing > Routing
   rules: edit the rule for `engine@vi-flo.org` so its action is **Send to a
   Worker**, `vi-flo-engine-mail`.

## Its rule

The same as `tools/actions/job_due.R`'s: a full run is one whose job ran and
succeeded - not a check, not an overnight try that stood down - and the job
is outstanding when there has been none in 4 days. Change one, change both.
