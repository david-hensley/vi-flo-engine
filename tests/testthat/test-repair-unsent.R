################################################################################
# The repair for the first v2.12 job, whose log went up without its files -
# delete with tools/migrations/repair_unsent_downloads_v2.12.R
################################################################################

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/repair_unsent_downloads_v2.12.R"))

test_that("a run's rows naming files that exist nowhere go; its others, and other runs', stay", {
  local_test_root()
  log <- read_table("download_log", as_text = "timestamp_utc")
  run <- "20260928T134705"
  # A second file of the same run, which did arrive
  kept <- log[log$run_id %in% run, ][1, ]
  kept$device_serial <- "z6-38175"
  kept$filepath <- "internal/device-data/zentra/z6-38175/z6-38175_20260928_20260928_20260928T134705_raw.rds"
  append_rows("download_log", kept)
  f <- file.path(Sys.getenv("VI_FLO_DATA_ROOT"), kept$filepath)
  dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
  saveRDS(data.frame(x = 1), f)
  before <- read_table("download_log", as_text = "timestamp_utc")

  capture.output(n <- remove_unsent_downloads(run))
  expect_equal(n, 1)
  expect_equal(nrow(read_table("download_log", as_text = "timestamp_utc")), nrow(before))

  capture.output(n <- remove_unsent_downloads(run, dry_run = FALSE))
  after <- read_table("download_log", as_text = "timestamp_utc")
  expect_equal(n, 1)
  expect_equal(nrow(after), nrow(before) - 1)
  expect_equal(after$filepath[after$run_id %in% run], kept$filepath)
  expect_equal(sum(!after$run_id %in% run), sum(!before$run_id %in% run))

  capture.output(n <- remove_unsent_downloads(run, dry_run = FALSE))
  expect_equal(n, 0)
})
