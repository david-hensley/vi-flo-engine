# The metadata's backups from before git, zipped into backup/, and backup/'s
# old snapshot cleared. Delete with
# tools/migrations/archive_metadata_backups_v2.11.R once it has been applied
# on both machines and released.

skip_if(!nzchar(Sys.which("rclone")), "rclone is not installed")
skip_if_not_installed("zip")

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/archive_metadata_backups_v2.11.R"))

#' A data root with backups, and an old snapshot in backup/
local_backups <- function(env = parent.frame()) {
  local_test_root(env = env)
  src <- file.path(wds("meta_internal"), "backups")
  dir.create(src, showWarnings = FALSE)
  for (f in c("maintenance_log_20261101_090000.csv", "download_log_20261102_070000.csv")) {
    writeLines(f, file.path(src, f))
  }
  snap <- file.path(wds("backup"), "metadata_internal_20261120")
  dir.create(file.path(snap, "backups"), recursive = TRUE, showWarnings = FALSE)
  writeLines("old", file.path(snap, "maintenance_log.csv"))
  writeLines("older", file.path(snap, "backups", "maintenance_log_20261001_000000.csv"))
  list(src = src, zip = file.path(wds("backup"), BACKUP_ARCHIVE_NAME),
       moves = withr::local_tempfile(fileext = ".csv", .local_envir = env))
}

test_that("the dry run changes nothing", {
  b <- local_backups()
  out <- capture.output(archive_metadata_backups(moves_path = b$moves))
  expect_match(paste(out, collapse = "\n"), "2 files, 2 not yet in")
  expect_true(dir.exists(b$src))
  expect_false(file.exists(b$zip))
  expect_false(file.exists(b$moves))
})

test_that("applied, the backups are zipped and their folder goes; the snapshot is recorded and goes", {
  b <- local_backups()
  capture.output(archive_metadata_backups(dry_run = FALSE, moves_path = b$moves))
  # The snapshot's own older backup too, flat beside the rest
  expect_setequal(zip::zip_list(b$zip)$filename,
                  c("maintenance_log_20261101_090000.csv", "download_log_20261102_070000.csv",
                    "maintenance_log_20261001_000000.csv"))
  expect_false(dir.exists(b$src))
  expect_equal(list.files(wds("backup"), recursive = TRUE, all.files = TRUE), BACKUP_ARCHIVE_NAME)
  m <- read_moved_files(b$moves)
  expect_setequal(m$old_path, c("backup/metadata_internal_20261120/maintenance_log.csv",
                                "backup/metadata_internal_20261120/backups/maintenance_log_20261001_000000.csv"))
  expect_true(all(m$new_path == ""))

  # Again, nothing to do
  expect_match(paste(capture.output(archive_metadata_backups(moves_path = b$moves)), collapse = "\n"),
               "Nothing to do")
})

test_that("the second machine adds only what the zip lacks", {
  b <- local_backups()
  capture.output(archive_metadata_backups(dry_run = FALSE, moves_path = b$moves))
  # The desktop: the same backups arrived in the zip; one more of its own
  dir.create(b$src)
  writeLines("same", file.path(b$src, "download_log_20261102_070000.csv"))
  writeLines("new", file.path(b$src, "run_log_20261130_070000.csv"))
  out <- capture.output(archive_metadata_backups(dry_run = FALSE, moves_path = b$moves))
  expect_match(paste(out, collapse = "\n"), "1 backup added")
  expect_length(zip::zip_list(b$zip)$filename, 4)
  expect_false(dir.exists(b$src))
})
