# VI-FLO Engine: Contributor Guide

How work on the engine actually happens: setting a machine up, the loop for a
change, and the rules the code depends on. The README says what the engine
does; this says how to change it without breaking it.

---

## Setting up a machine

Once per computer:

1. **Install** R 4.6 - the version the README names - and a current RStudio, Git, and rclone - which
   makes the offline snapshots
2. **Clone** this repository and
   [VI-FLO Tools](https://github.com/david-hensley/vi-flo-tools) beside it
3. **Run `setup_win.exe`** from this repository. It sets the environment
   variables (`VI_FLO_ENGINE_ROOT`, `VI_FLO_DATA_ROOT`) and writes this
   machine's `datamap_engine.csv`, which never travels between machines
4. **Add the API keys** with `tools/set_api_tokens.py`: ZentraCloud's, and
   the weekly email's (see the README's *API tokens*). They go in
   `api_tokens.csv`, which git ignores - never commit it
5. **Clone the metadata**, the private repository
   `vi-flo-engine-metadata`, into the data root as `metadata/internal/`.
   From then on it syncs
   itself: on opening start.R or the launcher, on quitting the metadata
   manager, with VI-FLO Tools' *Data and metadata* tick box, and in the
   weekly job
6. **Install the R packages** from CRAN: `zentraR`, `jsonlite`, `curl`, and for the tests
   `testthat` and `withr`
7. **Connect the data to Hugging Face**: install git-xet (`winget install
   git-xet`, then `git xet install` in a new PowerShell window); add
   `VI_FLO_HF_TOKEN` to `api_tokens.csv` - a fine-grained token, reading and
   writing the VI-FLO organization's repositories only - and run
   `set_api_tokens.py`; restart RStudio; then, after start.R, bring each
   dataset down:
   `for (k in c("discrete", "photos", "products", "device-data")) data_adopt(k, dry_run = FALSE)`
   - `data_adopt(k)` alone first shows what it would do. From then on
   start.R and the sync keep them up to date
8. **Set RStudio to keep no workspace or history files**: Tools > Global
   Options > General > Basic - untick *Restore .RData into workspace at
   startup*, set *Save workspace to .RData on exit* to *Never*, and untick
   *Always save history*. Otherwise each session leaves a `.Rhistory` in
   whatever folder it ended in, data folders included. For a one-word start,
   add a line to `Documents/.Rprofile` that defines `vf()` as running
   start.R:
   `local({ e <- new.env(); e$vf <- function() source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "code", "start.R")); attach(e, name = "vi-flo") })`

---

## The loop for a change

1. **Pull first**, with VI-FLO Tools' Pull tab. Two machines that both
   changed the same file make a merge to sort out; pulling first avoids most
   of them. The metadata and the data need no pull: start.R syncs them
2. **Start a session**: `source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
   "code/start.R"))`. It loads everything and says what state things are in,
   including whether the metadata is valid
3. **Make the change**, small and one thing at a time
4. **Try it on a copy** if it touches a metadata manager workflow:
   `sandbox_start()` (start.R loads it), run the workflow,
   `sandbox_changes()` to see what it did, `sandbox_end()`
5. **Run the tests**: `run_tests("cross-sections")` for the files a change
   touches, in seconds, while working; `run_tests()`, the whole suite, before
   a tag. start.R loads it. Every test must pass. A fixed bug arrives with the
   test that would have caught it - one test for the rule, not one per
   symptom
6. **Write the CHANGELOG entry** under `## [Unreleased]` - what changed and
   why, for someone with no context. Group it under Added, Changed or Fixed
7. **Commit and push with VI-FLO Tools**: Push tab, Engine, a one-line
   message. GitHub runs the whole suite on the push

A change to code Product 2 runs makes its files stale, and the weekly job
rebuilds them - and publishes them: products reach Hugging Face only from the
job, built by a tagged release. A build by hand is an experiment that stays
on its machine; `reset_products()` throws it away for what was published. To
publish at once rather than on Monday, tag, then press **Run workflow** on
the repository's Actions page. `build_p2_stale(dry_run = TRUE)` shows what a change will
cost before you commit it. A build refuses uncommitted code, so commit first.

---

## Releases

Versions follow the product ladder rather than strict semantic versioning -
see *Versions ahead* in `docs/ROADMAP.md`. To release:

1. Rename `## [Unreleased]` in `CHANGELOG.md` to `## [vX.Y] - YYYY-MM-DD`, and
   update the status line at the top of the README
2. Move that version's migrations from *In progress* to *Applied* in
   `tools/migrations/README.md`, and delete the spent scripts and their tests
3. Run the whole suite, `run_tests()`
4. Commit and push with VI-FLO Tools, with *Version update* ticked and the
   version typed. It pushes the commit first and tags it after, so the tag
   always names a commit already on GitHub

---

## Migrations

A change to a table's shape, or a one-off repair of its contents, is a script
in `tools/migrations/`. Its README sets out the rules: start from a commit
and end with one, safe to run twice, read raw, write through the data layer,
verify afterwards, never guess a value. A change to a table's columns lands
in one sitting with its release. A moved or deleted file needs no record:
git carries it. In practice:

1. Run it as a **dry run** first - `dry_run = TRUE` is the default - and read
   what it would do
2. **Apply** it: `dry_run = FALSE`
3. Mark it **APPLIED** with the date, in the script's header and the README
4. Run it on every machine that needs it - the metadata and the data reach
   the other through git - then delete it at the next release

---

## Rules the code depends on

Each of these exists because breaking it once caused a real problem. Several
are enforced by a test, which fails if they are broken.

- **Every table goes through the data layer.** `read_table()`,
  `write_table()` and `append_rows()` in `table_functions.R`, where
  `TABLE_SCHEMA` describes each table once - its columns, their types, its
  key. Nothing reads or writes a metadata CSV itself
- **A save never makes the metadata worse.** `write_table()` runs the
  validation and refuses a save that adds a problem. A change made of several
  saves goes inside `with_metadata_change()`, so it is checked once at the
  end and rolled back whole if it fails
- **Statuses are defined once**, in `table_functions.R`
  (`ACTIVE_STATUSES`, `TERMINAL_STATUSES`, `STATUS_MEANINGS`). A list of
  status words spelled out anywhere else fails a test
- **ZentraCloud is reached only through `zc_call()`.** The test suite closes
  it, so no test can touch the real account. A `zentraR::` call anywhere else
  fails a test
- **Devices are named, not numbered.** Show a logger with `device_label()`
  ("Glynn weather (z6-12866)") or `device_display_name()`; a bare serial
  means nothing to whoever reads it
- **A deployment ends everything on it.** Ports close and surveys stay with
  the deployment they were measured on; retiring a row goes through
  `retire_row()`, with the moment the logger actually left
- **Times are local to the project** (`America/Puerto_Rico`) on screen and in
  products, UTC in logs - each column says which
- **Workflows are tested by their answers.** A metadata manager workflow test
  feeds scripted answers through `with_inputs()` and checks what the workflow
  left in the tables and logs, in a throwaway root from
  `local_test_root()`

---

## When git needs a hand

VI-FLO Tools covers the everyday cases. When it reports something it cannot
resolve:

- **Push rejected - "fetch first"**: another machine pushed since you last
  pulled. Pull (git only), then push again
- **Merge conflict on pull**: git has marked the clashing lines in the named
  files between `<<<<<<<`, `=======` and `>>>>>>>`. Keep the right version of
  each, delete the marker lines, and commit - the commit finishes the merge
- **"Unable to create index.lock"**: another git process is running, or one
  crashed. Close other git programs; if it persists, delete `.git/index.lock`
- **"this machine and the other both changed ..."** when the metadata or a
  dataset syncs: both machines changed the same file before either synced.
  Nothing is lost and nothing was sent; the sync stops each time until
  `resolve_conflict()` - for the metadata, or `resolve_conflict("discrete")`
  and the like for a dataset - shows what differs and asks which to keep: this machine's, the other's,
  or, for a table, every row of both. Rows both machines added to the job's
  logs never stop it: they are all kept. Rare while one person keeps the
  metadata
