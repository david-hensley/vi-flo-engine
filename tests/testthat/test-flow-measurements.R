# Flow measurements: FlowTracker2 sets, the record, and the metadata manager
# workflow. The summaries are two real ones - sr2's of 1 May 2025 and lg1's
# abandoned attempt of 12 November 2024 - without their GPS positions; the
# rest of each set is a stand-in.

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
