# Migrations

One-off scripts that alter the structure or contents of the database, kept
separate from `/tools/` so that live utilities and spent scripts are never
confused for each other.

A script here has already been run. It is retained only so the change it made
is legible, and it will be deleted at the next version tag. Between tags,
those waiting are listed under *In progress*.

## The rule

**Applied on every machine, and released?** Delete it. Git history keeps it if
anyone ever needs to see what was done, and the change itself is recorded in
`CHANGELOG.md`.

**Not yet applied everywhere?** Leave it. A second machine that has not run a
migration still needs the script.

**A migration that moves, renames or deletes a file in the data root** needs
nothing more since v2.12: the data is in git, so the move or deletion
reaches the other machine and Hugging Face with the next sync. Until then
Box carried only copies, and each move was recorded in `data/moved_files.csv`
for the old copies to be cleared - kept, unused, until v3 removes Box's code.

**A migration that changes a table's columns** - adds, removes, renames or
reorders one - lands in one sitting with the release that reads them. The
weekly job runs the newest release tag against today's metadata, and stops on
a table whose columns its code does not know; and start.R and the metadata
manager, on main, expect the new columns the moment the change is committed.
So, once the change's work is complete and not before: commit it, tag it,
then run the migration, all before the next weekly job. A tag is always a
finished, working state - a column change waits for its work to be done
rather than being tagged halfway - but it may be a small release of its own
rather than waiting for others. The migration calls
`require_released_schema()` first, naming the tables it reshapes, and
refuses until the newest tag reads them.

Each file carries an `APPLIED:` line recording when it was run.

## What a migration should do

Every script here follows the same shape, and new ones should too:

- **Start from a commit, end with one.** The metadata is a git repository:
  anything uncommitted is committed before the migration touches a table, and
  its own change after, with `commit_metadata("what it did")` - one commit of
  its own, so a failure is undone from git. Files outside the metadata are
  backed up first, so a failure there is recoverable too.
- **Detect prior application** and exit cleanly. Safe to run twice.
- **Read with `read.csv()`**, not `load_zentra_metadata()`. Reading raw keeps
  every column a character string, so a migration sees the table exactly as
  it stands - including the shape it is changing, which the engine's schema
  may already have moved past.
- **Write through the data layer** - `write_table()` in `table_functions.R` -
  from v2.9 on. It writes the table in its one format, and refuses a value
  that is not its column's type. A migration that
  writes the file itself is a second way into the metadata, which is what the
  layer exists to end.

  The October 2026 migrations did not follow this and read through
  `load_zentra_metadata()` instead. Nothing was lost - `validate_metadata()`
  now checks every datetime field parses, and it passes - but the rule stands
  because that check was written after the fact rather than before.
- **Verify afterwards** and say what it checked. Where a migration renames
  files, verification should confirm that every path recorded in the logs
  still resolves to a file that exists - that is the check which catches a
  half-completed rename.
- **Never guess.** A new column is left blank rather than filled with a
  plausible value. An invented value looks authoritative and will never be
  questioned.

Where a migration is risky enough to want a preview, give it a `dry_run`
argument defaulting to `TRUE`, as `migrate_fb1_to_fb2.R` does.

## In progress

| Migration | What it does |
|---|---|
| `device_folders_v2.11.R` | Moves each Product 1 file into its device's folder - `zentra/z6-12885/`, `hobo/21352826/` - and rewrites `download_log.csv`'s paths to match; each move recorded in `data/moved_files.csv`, so Box and the desktop drop the old copies. Once, on the laptop, **after** v2.11 is tagged - it refuses before, since v2.10's job reads only the old layout - and before the data moves to Hugging Face. Its tests are the last part of `tests/testthat/test-data-git.R` |
| `data_to_hugging_face_v2.11.R` | Makes `internal/device-data`, `internal/discrete`, `internal/products` and `photos/` git repositories, datasets of the VI-FLO organization on Hugging Face. Once on **each** machine, laptop first, after the device folders: the first pushes everything, the second joins - sending what only it has, bringing down what it lacks, never deleting or overwriting, and stopping on a file the two hold differently. Needs git-xet and `VI_FLO_HF_TOKEN`. Its function, `data_adopt()`, stays in the engine: on a new machine it brings every dataset down |
| `repair_unsent_downloads_v2.12.R` | Removes the `download_log.csv` rows of the first v2.12.0 job, run `20261206T223346`, that name files which never reached Hugging Face - the job sent its log but not its readings, and the runner was thrown away. Rows whose file does exist are kept, and so is the run's `run_log.csv` row. No column change, so no tag: once, on one machine, after start.R; the other receives it with its next metadata sync. Its test is `tests/testthat/test-repair-unsent.R` |

## Applied

Every script below has been run and released. The scripts themselves are gone -
git history holds them, and because a migration changes DATA rather than code,
a second machine already has the result through its sync and never needs to
run one.

| Migration | Applied | What it did |
|---|---|---|
| `migrate_download_type.R` | 2026-08-23 | Added `download_type` to `download_log.csv`, backfilling existing rows as `automatic` |
| `migrate_add_model.R` | 2026-08-26 | Added `model` to `device_metadata.csv`, positioned after `mfger`, left blank |
| `migrate_fb1_to_fb2.R` | 2026-08-26 | Renamed station `fb1_vwc1` to `fb2_vwc1` across metadata, logs, archived files, and photos |
| `migrate_add_reach_length.R` | 2026-09-12 | Added `reach_length_m` - distance along the channel to a station's primary logger, without which a surveyed elevation difference cannot produce a slope |
| `migrate_fill_elevations.R` | 2026-09-12 | Looked up `elev` for every active device from USGS 3DEP, recording `elev_source` |
| `migrate_uvi_breadfruit_area.R` | 2026-09-26 | Set `area` on the UVI breadfruit soil moisture stations, grouping them as one experiment |
| `migrate_collapse_sr2_weather.R` | 2026-09-26 | Removed a row asserting the old logger was deployed at the new sr2_weather position - an artefact of logging one field operation as a relocation followed by a replacement |
| `migrate_fix_uvi_ports.R` | 2026-09-26 | Corrected four depths and every installation date on z6-13368. Established from the export's configuration history and from response lag to 49 rainfall events - the sensors are buried and cannot be checked by hand |
| `migrate_clear_api_archive.R` | 2026-09-26 | Deleted seventeen files downloaded through the v4 API, which baked port depths into column names so a corrected depth silently invalidated them |
| `migrate_device_data_layout.R` | 2026-09-27 | Reorganised raw data into `device-data/`, keyed by device rather than station |
| `migrate_download_log_serial.R` | 2026-09-28 | Added `device_serial` - a Product 1 download has no station, so the serial is what identifies it |
| `migrate_download_log_timezones.R` | 2026-09-28 | `timestamp` became `timestamp_utc`; reading times became project-local. A reading belongs to a place, a run timestamp to a moment |
| `migrate_utc_filename_stamps.R` | 2026-09-28 | Restamped 37 Product 1 filenames in UTC, matching the log rows that point at them |
| `migrate_metadata_approved.R` | 2026-09-28 | `download_approved` became `metadata_approved`, with `last_reviewed_utc` beside it. The flag alone said someone once confirmed the record, not whether that was this morning or in March |
| `migrate_clear_meaningless_roles.R` | 2026-09-28 | Cleared ten `device_role` values that meant neither of the two things a role can mean - including three separate stations at Limetree labelled primary, secondary and tertiary |
| `migrate_hobo_batch_review.R` | 2026-09-28 | Recorded a review of twenty HOBO records, blank only because the flag they inherited was forced FALSE for manual devices |
| `migrate_download_log_run_id.R` | 2026-09-30 | Added `run_id`, joining a Product 1 file, its download row and its run row |
| `migrate_products_layout.R` | 2026-10-01 | Reorganised the data root around what is held and what is made from it: `internal/device-data/` immutable and device-keyed, `internal/products/` regenerable and station-keyed. `raw` disappeared |
| `catchup_products_layout.R` | 2026-10-01 | Brought a second machine onto that layout. `rclone copy` never deletes, so a pull alone leaves the old folders in place - this retired them |
| `migrate_discrete_and_cleanup.R` | 2026-10-02 | Separated discrete measurements from logged series. A gauging and a discharge record hold the same quantity arrived at differently, one by an instrument on a schedule and one by a person standing in the stream |
| `migrate_backfill_to_product1.R` | 2026-10-03 | Gave the 26 parsed full-history exports their bookkeeping - date ranges and fetch stamps in the filenames, and a `download_log` row each - so they became Product 1 rather than intermediate working output |
| `migrate_fix_pit_depths_and_reviews.R` | 2026-10-06 | Corrected the six-port pit depths on three replicate-plot loggers, and cleared legacy review flags |
| `migrate_prototype_metadata.R` | 2026-10-11 | Wrote the prototype era into metadata: ten device rows for loggers that had recorded for a VI-FLO station and had none, including four HOBOlink sensors and Turpentine Run 2, whose station did not exist at all. Corrected deploy dates a device had inherited from its station's establishment, and the maintenance entries that named the device present now rather than the one present then |
| `migrate_prototype_metadata_2.R` | 2026-10-11 | Filled what the first pass left: device roles, Dorothea's surveyed reach, last-visit dates, and elevations for every row that lacked one. Corrected Reef Bay's coordinates, where three pairs had been in circulation and none was right |
| `migrate_fishbay_correction.R` | 2026-10-11 | Replaced a removal that never happened. A further export showed Fish Bay's upstream logger ran five months longer than the dossier had it, and left the gut when it was dug out after Tropical Storm Philippe |
| `migrate_device_facts_repair.R` | 2026-10-11 | Undid facts written per serial rather than per deployment, which had given a retired deployment its successor's dates. Restored declared logging intervals from a backup, and carried the Adventure elevation survey into metadata |
| `migrate_datetime_repair.R` | 2026-10-11 | Formatted eighteen datetime values stored as UNIX epochs, filled `last_download_date` on every Zentra row, and renamed five Product 1 files whose span was a day ahead of their own data |
| `migrate_u20_model_04.R` | 2026-10-17 | Corrected all 27 HOBO U20 stream gauge rows from `U20-001-01`, the 9 m model, to `U20-001-04`, the 4 m model they are. By explicit `unique_id`, because real `U20-001-01` loggers were joining at the ponds |
| `migrate_add_sensor_height.R` | 2026-10-17 | Added `sensor_height_cm` after `elev_source`: 200 on every weather row, blank elsewhere. On hydro blank means not yet measured, on vwc not applicable |
| `migrate_remove_windsor_note.R` | 2026-10-17 | Removed the Windsor Pond survey note logged as routine maintenance, before the survey was re-entered through the rebuilt single-device workflow |
| `migrate_known_unattributed.R` | 2026-10-18 | Created `known_unattributed.csv` with the eleven verified periods of readings that belong to no station - the plantain loggers, DiscoveryG's orchard year, R2R Farm in its shed and the rest - then, run again, added SR2 Hillside's weeks in storage |
| `migrate_hobo_log_rows.R` | 2026-11-03 | Repaired eight download-log rows the HOBO ingest had appended by position, two columns short, so the October 2026 offloads were never seen as logged and Product 2 skipped them |
| `migrate_retired_dates.R` | 2026-11-03 | Re-dated 13 retired rows and 12 port windows that routine visits and replacements had moved, so their Product 2 deployments ended when their loggers actually left; recorded three known unattributed periods |
| `check_layer_v2.9.R` | 2026-11-20 (before), 2026-11-20 (after: pass) | Not a migration: a record of every table and Product 2 file taken before the data layer, and the comparison that showed the layer changed nothing |
| `migrate_maintenance_log_v2.9.R` | 2026-11-21 | Step 4.1: entries name their deployment; `logged_utc`; `station_type` and `ports_updated` dropped; `elevation_survey` becomes `survey` |
| `migrate_logs_v2.9.R` | 2026-11-21 | Step 4.2: the download log drops `station` and gains `battery`; pending tasks name their deployment, with UTC stamps |
| `migrate_ports_v2.9.R` | 2026-11-21 | Step 4.3: port rows name their deployment; empty-port placeholders dropped; rain gauges excluded; a row spanning a move split in two |
| `migrate_device_metadata_v2.9.R` | 2026-11-21 | Step 4.4: `end_datetime` added - Product 2's ends, three by decision; machine-written columns and `expiry_date` dropped; `nonresponsive` retired |
| `migrate_surveys_v2.9.R` | 2026-11-21 | Step 4.5a: `surveys.csv` created - weather and pond sensor heights from the device table, and the field surveys as measured; each pair's chained fall checked against the log |
| `migrate_device_surveys_v2.9.R` | 2026-11-21 | Step 4.5b: `sensor_height_cm` and `reach_length_m` leave the device table, each value checked to be in `surveys.csv` first; each secondary takes its primary's elevation |
| `migrate_port_windows_v2.9.R` | 2026-11-21 | Step 7b: every port window clipped to its deployment's dates |
| `migrate_known_unattributed_v2.9.R` | 2026-11-22 | Item (a): `known_unattributed.csv` gains `archive`, TRUE on every existing whole-logger row |
| `migrate_device_names_v2.9.R` | 2026-11-22 | Item (c): blank device names filled from ZentraCloud; rows it cannot name are listed |
| `migrate_day_end_placeholders_v2.9.R` | 2026-11-22 | Retired rows that ended at 23:59:59 on the day their successor went in end at the successor's deploy time instead, their ports with them; each logged |
| `migrate_station_photos_v2.10.R` | 2026-11-28 | Moved the station photos from `metadata/internal/station_photos/` to `photos/station_photos/`, out of what became the metadata's git repository |
| `repair_event_entry_dates_v2.10.R` | 2026-11-28 | Re-dated four maintenance log event entries to the deployment start or end they record; six older ones were left as they stand |
| `tidy_gut_surveys_v2.10.R` | 2026-11-29 | Split `gut_surveys/` into `slope/` and `cross_sections/`, renamed October 2026's laser surveys to the standard stem, and deleted `laser_surveys_2026-10.R`, its method kept in the data dictionary. The other machine's old copies are cleared through `data/moved_files.csv` |
| `import_prototype_cross_sections_v2.10.R` | 2026-11-29 | Brought the prototype's cross sections in from `gutsurveys.csv`: eight stations, dated on or before 3 September 2023 |
| `import_flow_measurements_v2.10.R` | 2026-11-29 | Brought every earlier flow measurement into `flow_measurements.csv` - 24 measurements, the eleven FlowTracker2 sets filed whole |
| `complete_flow_measurements_v2.10.R` | 2026-11-29 | Gave the hand-written flow measurements their meter, GeoPacks in 2022 and FlowTracker2 from late 2023, and each dated measurement a `flow_measurement` maintenance entry |
| `repair_last_visits_v2.10.R` | 2026-11-29 | Moved forward the `last_visit` of fb2_hydro's two loggers, which a visit logged late had moved back |
| `move_metadata_to_git_v2.10.R` | 2026-11-30 | Made `metadata/internal/` a git repository, `vi-flo-engine-metadata` on GitHub: the laptop's tables the first commit on 29 November, the desktop joining on the 30th with its download job's two logs. Its tests, `tests/testthat/test-metadata-git.R`, stay: they test the sync |
| `archive_metadata_backups_v2.11.R` | 2026-12-05 | Zipped the laptop's 194 table backups into `backup/metadata_backups_before_git.zip` and deleted `metadata/internal/backups/`; deleted `backup/`'s old snapshot of the metadata, 258 files, whose 164 backups the zip already held. The desktop's folder is left for git to ignore, to be deleted by hand |
| `port_serials_and_notes_v2.12.R` | 2026-12-06 | Added `sensor_serial` and `note` to `zentra_ports.csv`, after v2.12.0 was tagged; filled the serials of the 8 ports in use that ZentraCloud reports one for - only the digital ATMOS 41s do; the analog TEROS 10 and ECRN-50 carry none |
