# The weekly job

The weekly job runs on **GitHub Actions** - GitHub's own servers - early
every Monday, and whenever it is started by hand: the **Run workflow**
button, or an email saying `run weekly` to engine@vi-flo.org. No computer of
ours needs to be on.

GitHub may start a scheduled run hours late, or drop it - it dropped the
first, on 7 December 2026 - so Monday has six overnight tries, at 12:43 to
5:43 am Virgin Islands time. Each first asks whether the job is due
(`tools/actions/job_due.R`): it is when no full run has succeeded in the last
4 days, and no try starts the job after 6:45 am, so a try GitHub fires late
never runs at a surprise hour. The first due try runs the job; the rest stand
down in a minute, and show in the list as "weekly job, overnight try". At
7:45 am a Cloudflare Worker checks too, and if the job is still outstanding
emails the recipients, again on Wednesday; answering `run weekly` starts it
(`tools/cloudflare/README.md`). Since v2.12 there is no
Windows scheduled task; a machine that still has one should have it deleted
(see *From a machine to GitHub*, below).

The workflow is `.github/workflows/weekly-job.yml`. It makes GitHub's empty
machine a VI-FLO machine for one run - R and the packages, a data root with
the metadata and the device data and products from Hugging Face
(`tools/actions/prepare_runner.R`) - then runs `code/jobs/download_job.R`,
which hands over to the newest release as it does anywhere. Never two runs at
once; a run is stopped after three hours.

Every run of the job ends in the weekly email from engine@vi-flo.org; a
Monday that has none by 7:45 brings the Worker's instead. If GitHub's machine fails before the job
can send it - a package that will not install, say - GitHub emails its own
notice of the failed run to the repository's owner.

---

## Running it by hand

**From GitHub**: the repository's **Actions** tab, **weekly job**, **Run
workflow**. Works from a phone. Ticking **Only check** sets everything up -
the packages, the metadata, the datasets - and checks the newest release, but
downloads and publishes nothing: the way to try a change to the workflow.

**From a machine**, when GitHub cannot: double-click
`tools/download/run_download.bat`. The same job, the same release, and it
publishes the same way. It first asks GitHub whether its run is going, and
stops rather than run alongside; run it again once GitHub's has finished.

---

## The secrets

The runner gets its keys from the repository's secrets - **Settings**,
**Secrets and variables**, **Actions** - never from a file:

| Secret | What it is |
|---|---|
| `ZENTRACLOUD_V5_TOKEN` | The ZentraCloud key, as in `api_tokens.csv` |
| `VI_FLO_HF_TOKEN` | The Hugging Face token, as in `api_tokens.csv` |
| `METADATA_TOKEN` | A GitHub fine-grained token with read and write access to the contents of `vi-flo-engine-metadata` only |
| `CLOUDFLARE_EMAIL_TOKEN` | The weekly email's sending token, as in `api_tokens.csv` |
| `CLOUDFLARE_ACCOUNT_ID` | As in `api_tokens.csv` |
| `VI_FLO_EMAIL_TO` | The addresses, separated by semicolons, as in `api_tokens.csv` |

A secret that changes in `api_tokens.csv` must be changed here too.

---

## From a machine to GitHub

Until v2.12 the job ran on the office desktop from two Windows scheduled
tasks: *VI-FLO weekly download* and *VI-FLO download catch-up prompt*. On any
machine that has them, open **Task Scheduler** and delete both - a machine
running the job on its own would publish alongside GitHub's.

---

## Which code the job runs

The newest release tag on GitHub (`v2.11.0`, `v2.12.0`, ...), never the
engine folder's own code. The job started from the engine folder only hands
over: it finds the newest tag, clones it into a temporary folder, checks every
file in the release arrived, checks the metadata's columns are ones that
release can read, runs the job from the copy, and deletes it.

Each Product 2 file's manifest row names the release that built it, under
`engine_release`, beside the commit under `engine`.

To have the job run new code - and rebuild whatever Product 2 files it
changes - tag a release. Nothing else does it.

To try the handover without downloading anything, after `start.R`:

```r
run_job_from_release(check_only = TRUE)
```

---

## When something is wrong

The weekly email says what failed. The run's whole log is on the Actions tab,
under that run, for 90 days.

- **GitHub's own failure notice, and no weekly email** - the runner failed
  before the job: a package, git-xet, or a secret. The run's log on the
  Actions tab names the step
- **`Not run: ...`** - the job could not hand over to the release, and
  downloaded nothing that week; ZentraCloud keeps 914 days, so the next run
  catches up
- **"ran with problems"** - the job ran, but something was not sent or not
  built; the email names it, and the next run tries again
