# VI-FLO Engine: Contributor Guide

How work on the engine actually happens: setting a machine up, the loop for a
change, and the rules the code depends on. The README says what the engine
does; this says how to change it without breaking it.

---

## Setting up a machine

Once per computer:

1. **Install** R 4 or later (RStudio recommended), Git, and rclone configured
   with the Box remote (see `RCLONE_SETUP.md` in VI-FLO Tools)
2. **Clone** this repository and
   [VI-FLO Tools](https://github.com/david-hensley/vi-flo-tools) beside it
3. **Run `setup_win.exe`** from this repository. It sets the environment
   variables (`VI_FLO_ENGINE_ROOT`, `VI_FLO_DATA_ROOT`) and writes this
   machine's `datamap_engine.csv`, which never travels between machines
4. **Add the API keys** with `tools/set_api_tokens.py`: ZentraCloud's, and
   the weekly email's (see the README's *API tokens*). They go in
   `api_tokens.csv`, which git ignores - never commit it
5. **Clone the metadata**, the private repository
   `vi-flo-engine-metadata`, into the data root as `metadata/internal/`,
   after pulling the rest of the data root from Box. From then on it syncs
   itself: on opening start.R or the launcher, on quitting the metadata
   manager, and in the weekly job
6. **Install the R packages**: `zentraR`, `jsonlite`, `curl`, `zip`, and for the tests
   `testthat` and `withr`
7. **Connect the data to Hugging Face**: install git-xet (`winget install
   git-xet`, then `git xet install` in a new PowerShell window); add
   `VI_FLO_HF_TOKEN` to `api_tokens.csv` - a fine-grained token, reading and
   writing the VI-FLO organization's repositories only - and run
   `set_api_tokens.py`; restart RStudio; then, after start.R,
   `move_data_to_hugging_face()` from
   `tools/migrations/data_to_hugging_face_v2.11.R`, a dry run first. On a new
   machine it brings every dataset down. Until that script is retired, it is
   the way in; after, clone each dataset into its folder

---

## The loop for a change

1. **Pull first**, with VI-FLO Tools' Pull tab - git, and Box if the data
   may have moved. Two machines that both changed the same file make a merge
   to sort out; pulling first avoids most of them. The metadata and the data
   need no pull: start.R syncs them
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
   message, *Upload data to Box* ticked if the data changed. After the
   upload it clears, on its own, the old copies of files recorded as moved
   or deleted, and retired product files and empty product folders on Box.
   GitHub runs the whole suite on the push

A change to code Product 2 runs makes its files stale, and the weekly job
rebuilds them - and publishes them: products reach Hugging Face only from the
job, built by a tagged release. A build by hand is an experiment that stays
on its machine; `reset_products()` throws it away for what was published. To
publish at once rather than on Monday, tag, then run
`tools/download/run_download.bat`. `build_p2_stale(dry_run = TRUE)` shows what a change will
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
in one sitting with its release, and a moved or deleted file is recorded in
`data/moved_files.csv`. In practice:

1. Run it as a **dry run** first - `dry_run = TRUE` is the default - and read
   what it would do
2. **Apply** it: `dry_run = FALSE`
3. Mark it **APPLIED** with the date, in the script's header and the README
4. Run it on every machine that needs it - the metadata reaches the other
   through git, and recorded moves reach it through the job - then delete it
   at the next release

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
- **"this machine and the other both changed ..."** when the metadata syncs:
  both machines changed the same table before either synced. Nothing is lost
  and nothing was sent; the sync tries again each time, and stops again,
  until the two are joined by hand in `metadata/internal/` - a merge like any
  other, in that repository. Rare while one person keeps the metadata
