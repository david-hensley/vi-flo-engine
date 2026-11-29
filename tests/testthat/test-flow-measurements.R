# Flow measurements: FlowTracker2 sets, the record, the metadata manager
# workflow, and the migration bringing in the earlier ones. The summaries are
# two real ones - sr2's of 1 May 2025 and lg1's abandoned attempt of
# 12 November 2024 - without their GPS positions; the rest of each set is a
# stand-in. Delete the migration's tests with
# tools/migrations/import_flow_measurements_v2.10.R once it is released.

ft_fixture <- function(name) fixture_path("flowtracker", name)

#' A FlowTracker2 set in a folder: the real summary, stand-ins for the rest
put_set <- function(dir, stem, summary = paste0(stem, ".ft.dis.csv")) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  file.copy(ft_fixture(summary), file.path(dir, paste0(stem, ".ft.dis.csv")))
  for (sfx in setdiff(FLOWTRACKER_SUFFIXES, ".ft.dis.csv")) {
    writeLines(paste(stem, sfx), file.path(dir, paste0(stem, sfx)))
  }
}

test_that("a summary is read: times, discharge, both uncertainties, failed checks", {
  s <- read_flowtracker_summary(ft_fixture("SR2_20250501-122249.ft.dis.csv"))
  expect_equal(s$site, "SR2")
  expect_equal(s$start, "2025-05-01 12:06:27")
  expect_equal(s$end, "2025-05-01 12:22:49")
  expect_equal(s$discharge, 0.023)
  expect_equal(s$width, 4.4); expect_equal(s$area, 0.984)
  expect_equal(s$iso, 5.323); expect_equal(s$ive, 17.477)
  expect_equal(s$stations, 12)
  expect_length(s$failed, 0)

  j <- read_flowtracker_summary(ft_fixture("JH_20241112-171027.ft.dis.csv"))
  expect_true(is.na(j$discharge))
  expect_equal(j$stations, 1)
  expect_true("Pre_Calculation_Validation" %in% j$failed)
  expect_match(read_flowtracker_summary(tempfile()), "No summary file")
})

test_that("sets are found by stem; filed ones are told from those waiting", {
  local_test_root()
  dir <- flowtracker_dir()
  put_set(dir, "SR2_20250501-122249")
  put_set(dir, "sr2_hydro_20250501-122249", "SR2_20250501-122249.ft.dis.csv")
  s <- flowtracker_sets(dir)
  expect_equal(nrow(s), 2)
  expect_equal(s$files, c(6L, 6L))
  expect_equal(s$filed[s$stem == "SR2_20250501-122249"], FALSE)
  expect_equal(s$filed[s$stem == "sr2_hydro_20250501-122249"], TRUE)
})

test_that("a set is filed whole under the station and the FlowTracker's timestamp", {
  local_test_root()
  dir <- flowtracker_dir()
  put_set(dir, "SR2_20250501-122249")
  s <- read_flowtracker_summary(file.path(dir, "SR2_20250501-122249.ft.dis.csv"))
  new <- flowtracker_filed_stem("sr2_hydro", "SR2_20250501-122249", s)
  expect_equal(new, "sr2_hydro_20250501-122249")
  expect_true(file_flowtracker_set(dir, "SR2_20250501-122249", dir, new))
  expect_setequal(list.files(dir), paste0(new, FLOWTRACKER_SUFFIXES))
  # A name without the timestamp takes it from the end time
  expect_equal(flowtracker_filed_stem("sr2_hydro", "measured at sr2", s), "sr2_hydro_20250501-122249")
})

test_that("the record takes each measurement once, and reads back as written", {
  local_test_root()
  s <- read_flowtracker_summary(ft_fixture("SR2_20250501-122249.ft.dis.csv"))
  row <- flowtracker_row(s, "sr2_hydro", "sr2_hydro_20250501-122249")
  expect_true(add_flow_measurements(row))
  expect_match(add_flow_measurements(row), "Already recorded")
  x <- read_flow_measurements()
  expect_equal(nrow(x), 1)
  expect_equal(x$discharge_m3s, 0.023)
  expect_equal(x$uncertainty_ive_pct, 17.477)
  expect_equal(format(x$start, "%Y-%m-%d %H:%M"), "2025-05-01 12:06")
  expect_equal(x$time_is, "exact")
  expect_equal(nrow(read_flow_measurements("lg1_hydro")), 0)

  bad <- flow_row("sr1_hydro", NA, NA, "exact", 0.1, source = "x")
  expect_match(add_flow_measurements(bad), "a measured time with no start")
  expect_match(add_flow_measurements(flow_row("sr1_hydro", "2022-09-18 12:00", NA, "guessed", 0.1, source = "x")),
               "unknown time_is")
})

test_that("an abandoned attempt is recorded with no discharge, and says why", {
  j <- read_flowtracker_summary(ft_fixture("JH_20241112-171027.ft.dis.csv"))
  r <- flowtracker_row(j, "lg1_hydro", "lg1_hydro_20241112-171027")
  expect_true(is.na(r$discharge_m3s))
  expect_equal(r$notes, "no discharge: 1 station; failed Pre_Calculation_Validation")
  expect_length(flow_problems(r), 0)
})

#### The workflow ####

test_that("a FlowTracker2 set becomes a flow measurement, filed and logged", {
  local_test_root()
  dir <- flowtracker_dir()
  put_set(dir, "SR2_20250501-122249")
  run <- with_inputs(c("1",                     # logged by DAH
                       "1",                     # the one set waiting
                       "bta2_hydro",            # the fixture's only current hydro station
                       "Y"), ui_flow_measurement())
  expect_true(isTRUE(run$value))
  out <- paste(run$output, collapse = "\n")
  expect_match(out, "Discharge   0.023 m3/s")
  expect_match(out, "5.323% \\(ISO\\), 17.477% \\(IVE\\)")
  expect_setequal(list.files(dir), paste0("bta2_hydro_20250501-122249", FLOWTRACKER_SUFFIXES))
  x <- read_flow_measurements()
  expect_equal(x$source, "bta2_hydro_20250501-122249")
  log <- read_table("maintenance_log", remember = FALSE)
  entry <- log[log$action_type == "flow_measurement", ]
  expect_equal(nrow(entry), 1)
  expect_equal(entry$field_visit_date, as.Date("2025-05-01"))
  expect_match(entry$details, "0.023 m3/s by FlowTracker2")
})

test_that("an attempt with no discharge is filed only if asked, and canceling leaves it waiting", {
  local_test_root()
  dir <- flowtracker_dir()
  put_set(dir, "JH_20241112-171027")
  run <- with_inputs(c("1", "1", "bta2_hydro", "N"), ui_flow_measurement())
  expect_null(run$value)
  expect_match(paste(run$output, collapse = "\n"), "File it anyway, with no discharge")
  expect_equal(flowtracker_sets(dir)$filed, FALSE)
  expect_false(file.exists(flow_measurements_path()))

  run <- with_inputs(c("1", "1", "bta2_hydro", "Y"), ui_flow_measurement())
  expect_true(isTRUE(run$value))
  expect_true(is.na(read_flow_measurements()$discharge_m3s))
})

test_that("with nothing waiting, it says where the sets go", {
  local_test_root()
  run <- with_inputs("1", ui_flow_measurement())
  expect_null(run$value)
  expect_match(paste(run$output, collapse = "\n"), "No measurements waiting")
})

#### The migration ####

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/import_flow_measurements_v2.10.R"))

#' An archive like Raw-FlowTracker, the field log and qfits
flow_archive <- function() {
  root <- tempfile("ft-archive-")
  put_set(file.path(root, "SR2"), "SR2_20250501-122249")
  put_set(root, "SR2_20250501-122249")                      # a top-level copy, the same bytes
  put_set(file.path(root, "JH"), "JH_20241112-171027")
  dir.create(file.path(root, "Adv"))
  writeLines("ft", file.path(root, "Adv", "River_20241112-173159.ft"))
  writeLines("pdf", file.path(root, "Adv", "River_20241112-173159.ft.pdf"))
  log <- tempfile(fileext = ".csv")
  writeLines(c("site,date,time,q", "SR1,9/18/2022,12:00,0.215183333", "SR1,11/21/2023,19:15,0.003"), log)
  q <- tempfile(fileext = ".csv")
  writeLines(c('"site","level","q","date"', '"SR1",0.18221,0.215183333,NA', '"SR2",0.27,0,NA',
               '"SR2",0.5,0.023,2025-05-01 12:15:00', '"Jolly Hill",0.105,0.0026,NA', '"TR1",NA,NA,NA'), q)
  list(dir = root, log = log, qfits = q)
}

test_that("the archive's sets, the field log and qfits make one record, each measurement once", {
  local_test_root()
  a <- flow_archive()
  p <- plan_flow_measurements(a$dir, a$log, a$qfits, load_zentra_metadata())
  r <- p$rows
  expect_equal(nrow(r), 5)
  expect_equal(sort(p$sets$new_stem), c("lg1_hydro_20241112-171027", "sr2_hydro_20250501-122249"))
  expect_match(p$left_out, "River_20241112-173159 \\(no station\\)")
  expect_match(p$skipped, "gauge of zero flow")
  # qfits' level goes to the measurement it describes
  expect_equal(r$prototype_stage_m[r$source == "sr2_hydro_20250501-122249"], 0.5)
  expect_equal(r$prototype_stage_m[r$station_id == "sr1_hydro" & r$discharge_m3s > 0.2], 0.18221)
  expect_true(is.na(r$prototype_stage_m[r$station_id == "sr1_hydro" & r$discharge_m3s < 0.01]))
  expect_equal(unique(r$instrument[r$source == FLOW_RAW_LOG]), "unknown")
  expect_equal(r$time_is[r$source == FLOW_RAW_LOG], c("logged", "logged"))
  # Jolly Hill's undated one: a range ending at lg1's first dated measurement
  jh <- r[r$source == FLOW_RAW_QFITS, ]
  expect_equal(jh$time_is, "within")
  expect_equal(substr(jh$end, 1, 10), "2024-11-12")
  expect_equal(jh$prototype_stage_m, 0.105)
})

test_that("the dry run writes nothing; applied, it files and records; again, nothing", {
  local_test_root()
  a <- flow_archive()
  out <- capture.output(import_flow_measurements(a$dir, a$log, a$qfits))
  expect_match(paste(out, collapse = "\n"), "5 measurement\\(s\\): 2 FlowTracker2 set\\(s\\) to file")
  expect_false(file.exists(flow_measurements_path()))
  expect_length(list.files(flowtracker_dir(create = FALSE)), 0)

  capture.output(r <- import_flow_measurements(a$dir, a$log, a$qfits, dry_run = FALSE))
  expect_true(r)
  expect_equal(nrow(read_flow_measurements()), 5)
  expect_setequal(list.files(flowtracker_dir()),
                  c(paste0("sr2_hydro_20250501-122249", FLOWTRACKER_SUFFIXES),
                    paste0("lg1_hydro_20241112-171027", FLOWTRACKER_SUFFIXES)))
  hydro <- dirname(flow_measurements_path())
  expect_true(all(file.exists(file.path(hydro, c(FLOW_RAW_LOG, FLOW_RAW_QFITS)))))
  expect_true(file.exists(file.path(a$dir, "SR2", "SR2_20250501-122249.ft")))   # the archive is only read

  out <- capture.output(import_flow_measurements(a$dir, a$log, a$qfits, dry_run = FALSE))
  expect_match(paste(out, collapse = "\n"), "Already in the record")
})

test_that("files that are not the field log or qfits are refused", {
  local_test_root()
  a <- flow_archive()
  expect_error(import_flow_measurements(a$dir, a$qfits, a$qfits), "Not measured_discharge.csv")
  expect_error(import_flow_measurements(a$dir, a$log, a$log), "Not qfits.csv")
  expect_error(import_flow_measurements(tempfile(), a$log, a$qfits), "Raw-FlowTracker")
})

#### Completing the earlier ones ####

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/complete_flow_measurements_v2.10.R"))

test_that("hand-written measurements get their meter by year; ones with files keep theirs", {
  x <- data.frame(instrument = c("unknown", "unknown", "unknown", "flowtracker2"),
                  source = c("prototype_measured_discharge.csv", "prototype_measured_discharge.csv",
                             "prototype_qfits.csv", "sr2_hydro_20250501-122249"),
                  start = as.POSIXct(c("2022-09-18 12:00", "2023-11-21 19:15", NA, "2025-05-01 12:06"), tz = PROJECT_TZ),
                  end = as.POSIXct(c(NA, NA, "2024-02-26", "2025-05-01 12:22"), tz = PROJECT_TZ),
                  stringsAsFactors = FALSE)
  expect_equal(flow_meter_by_year(x), c("geopacks", "flowtracker2", "flowtracker2", "flowtracker2"))
})

test_that("the meters are set, each dated measurement's day is logged once, and again nothing", {
  local_test_root()
  a <- flow_archive()
  put_set(file.path(a$dir, "Adv"), "Adv_20261020-113232", "SR2_20250501-122249.ft.dis.csv")
  capture.output(import_flow_measurements(a$dir, a$log, a$qfits, dry_run = FALSE))
  # bta2's measurement, its summary borrowed, dated while bta2's loggers are in
  r <- utils::read.csv(flow_measurements_path(), colClasses = "character", na.strings = "")
  i <- r$station_id == "bta2_hydro"
  r$start[i] <- "2026-10-20 11:10:00"; r$end[i] <- "2026-10-20 11:32:32"
  utils::write.csv(r, flow_measurements_path(), row.names = FALSE, na = "")

  out <- paste(capture.output(complete_flow_measurements()), collapse = "\n")
  expect_match(out, "3 meter\\(s\\) to set, 1 entr\\(ies\\) to log")
  expect_match(out, "skipped, no logger at the station that day")
  capture.output(complete_flow_measurements(dry_run = FALSE))

  x <- read_flow_measurements()
  expect_equal(x$instrument[x$station_id == "sr1_hydro" & format(x$start, "%Y") == "2022"], "geopacks")
  expect_equal(x$instrument[x$station_id == "sr1_hydro" & format(x$start, "%Y") == "2023"], "flowtracker2")
  expect_equal(x$notes[x$station_id == "sr1_hydro" & format(x$start, "%Y") == "2022"], FLOW_NO_FILES_NOTE)
  log <- read_table("maintenance_log", remember = FALSE)
  e <- log[log$action_type == "flow_measurement", ]
  expect_equal(nrow(e), 1)
  expect_equal(e$station_id, "bta2_hydro")
  expect_match(e$details, "0.023 m3/s by FlowTracker2")

  out <- paste(capture.output(complete_flow_measurements(dry_run = FALSE)), collapse = "\n")
  expect_match(out, "already done")
  expect_equal(sum(read_table("maintenance_log", remember = FALSE)$action_type == "flow_measurement"), 1)
})
