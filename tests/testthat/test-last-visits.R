# The repair of last visits moved back before update_last_visit() moved only
# forward. Delete with tools/migrations/repair_last_visits_v2.10.R once it is
# applied and released.

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/repair_last_visits_v2.10.R"))

log_visit <- function(date, action = "inspection", station = "bta2_hydro", uid = "t-0001") {
  write_maintenance_entry(field_visit_date = as.Date(date), station_id = station, unique_id = uid,
                          action_type = action, details = "test", logged_by = "DAH")
}

test_that("a last visit behind a logged visit is found; one from the desk is not a visit", {
  local_test_root()
  log_visit("2026-11-20")
  log_visit("2026-11-25", action = "status_change")
  b <- last_visits_behind(read_table("device_metadata", remember = FALSE),
                          read_table("maintenance_log", remember = FALSE))
  expect_setequal(b$unique_id, c("t-0001", "t-0002"))
  expect_equal(unique(b$latest), as.Date("2026-11-20"))
  expect_equal(unique(b$action), "inspection")
})

test_that("the dry run lists them and changes nothing; applied, they move forward, and again nothing", {
  local_test_root()
  log_visit("2026-11-20")
  before <- read_table("device_metadata", remember = FALSE)$last_visit
  out <- paste(capture.output(repair_last_visits()), collapse = "\n")
  expect_match(out, "2 to move forward")
  expect_match(out, "2026-10-14 -> 2026-11-20")
  expect_identical(read_table("device_metadata", remember = FALSE)$last_visit, before)

  out <- paste(capture.output(r <- repair_last_visits(dry_run = FALSE)), collapse = "\n")
  expect_true(r)
  m <- read_table("device_metadata", remember = FALSE)
  expect_equal(as.Date(m$last_visit[m$unique_id %in% c("t-0001", "t-0002")]), as.Date(c("2026-11-20", "2026-11-20")))
  expect_match(paste(capture.output(repair_last_visits()), collapse = "\n"), "None")
})

test_that("a visit before a deployment began, and a retired row, are left alone", {
  local_test_root()
  log_visit("2020-01-01")
  m <- read_table("device_metadata", remember = FALSE)
  m$deploy_datetime[m$unique_id == "t-0001"] <- as.POSIXct("2026-01-01 10:00", tz = PROJECT_TZ)
  m$last_visit[m$unique_id == "t-0002"] <- as.Date("2026-10-14")
  b <- last_visits_behind(m, read_table("maintenance_log", remember = FALSE))
  expect_false("t-0001" %in% b$unique_id)
  expect_false("t-0003" %in% b$unique_id)   # removed
})
