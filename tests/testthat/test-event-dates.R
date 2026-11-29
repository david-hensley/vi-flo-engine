# Event entries dated as the deployment start or end they record. Delete the
# repair's tests with tools/migrations/repair_event_entry_dates_v2.10.R once it
# has been applied; keep the check's.

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
                 "tools/migrations/repair_event_entry_dates_v2.10.R"))

#' Adds an entry straight to the file, as an older workflow would have
add_raw_entry <- function(date, station, uid, action,
                          logged = format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC")) {
  path <- table_path("maintenance_log")
  m <- read.csv(path, stringsAsFactors = FALSE, colClasses = "character")
  row <- m[1, ]
  row$logged_utc <- logged; row$field_visit_date <- date
  row$station_id <- station; row$unique_id <- uid; row$action_type <- action
  row$details <- "test"; row$logged_by <- "DAH"
  write.csv(rbind(m, row), path, row.names = FALSE, na = "")
  nrow(m) + 1
}
deploy_day <- function(uid) format(local_date(meta_row(uid)$deploy_datetime))

test_that("an event entry dated as its deployment's start passes; one a day out is found", {
  local_test_root()
  expect_equal(nrow(event_entry_mismatches(read_table("maintenance_log", remember = FALSE),
                                           load_zentra_metadata())), 0)
  good <- add_raw_entry(deploy_day("t-0007"), "zzb_hydro", "t-0007", "device_added")
  bad <- add_raw_entry(format(as.Date(deploy_day("t-0002")) + 1), "bta2_hydro", "t-0002",
                       "device_replacement")
  off <- event_entry_mismatches(read_table("maintenance_log", remember = FALSE), load_zentra_metadata())
  expect_equal(off$row, bad)
  expect_equal(format(off$expected), deploy_day("t-0002"))
  v <- capture.output(r <- validate_metadata(verbose = TRUE))
  expect_true(any(grepl("EVENT_ENTRY_DATE|dated differently from the deployment", v)))
})

test_that("entries logged before the check began are left alone by validation", {
  local_test_root()
  add_raw_entry("2024-11-11", "bta2_hydro", "t-0002", "device_replacement",
                logged = "2024-11-11 15:00:00")
  maint <- read_table("maintenance_log", remember = FALSE)
  expect_equal(nrow(event_entry_mismatches(maint, load_zentra_metadata())), 1)
  expect_equal(nrow(event_entry_mismatches(maint, load_zentra_metadata(),
                                           since = EVENT_ENTRY_CHECKED_FROM)), 0)
  v <- capture.output(validate_metadata(verbose = TRUE))
  expect_false(any(grepl("dated differently from the deployment", v)))
})

test_that("a removal is dated as its deployment's end", {
  local_test_root()
  m <- load_zentra_metadata()
  end <- format(local_date(m$end_datetime[m$unique_id == "t-0003"]))
  add_raw_entry(end, "rb2_hydro", "t-0003", "device_removal")
  expect_equal(nrow(event_entry_mismatches(read_table("maintenance_log", remember = FALSE), m)), 0)
  add_raw_entry(format(as.Date(end) + 2), "rb2_hydro", "t-0003", "device_removal")
  expect_equal(nrow(event_entry_mismatches(read_table("maintenance_log", remember = FALSE), m)), 1)
})

test_that("a workflow can no longer save a misdated event entry", {
  local_test_root()
  out <- capture.output(
    r <- create_maintenance_entry(field_visit_date = as.Date(deploy_day("t-0002")) + 1,
                                  station_id = "bta2_hydro", unique_id = "t-0002",
                                  action_type = "device_replacement", details = "test",
                                  logged_by = "DAH"))
  expect_false(isTRUE(r))
  expect_true(any(grepl("EVENT_ENTRY_DATE", out)))
})

test_that("the repair lists in a dry run, re-dates on the go-ahead, and leaves skipped rows alone", {
  local_test_root()
  a <- add_raw_entry(format(as.Date(deploy_day("t-0002")) + 1), "bta2_hydro", "t-0002", "device_replacement")
  b <- add_raw_entry(format(as.Date(deploy_day("t-0007")) + 3), "zzb_hydro", "t-0007", "device_added")
  before <- readLines(table_path("maintenance_log"))
  out <- capture.output(repair_event_entry_dates())
  expect_match(paste(out, collapse = "\n"), "2 to re-date")
  expect_identical(readLines(table_path("maintenance_log")), before)

  out <- capture.output(repair_event_entry_dates(dry_run = FALSE, skip = b))
  expect_match(paste(out, collapse = "\n"), "1 entry re-dated")
  log <- read_table("maintenance_log", remember = FALSE)
  expect_equal(format(log$field_visit_date[a]), deploy_day("t-0002"))
  expect_equal(format(log$field_visit_date[b]), format(as.Date(deploy_day("t-0007")) + 3))
  expect_equal(log$details[a], "test")

  out <- capture.output(repair_event_entry_dates(dry_run = FALSE))
  expect_equal(nrow(event_entry_mismatches(read_table("maintenance_log", remember = FALSE),
                                           load_zentra_metadata())), 0)
  expect_match(paste(capture.output(repair_event_entry_dates()), collapse = "\n"), "Nothing to do")
})
