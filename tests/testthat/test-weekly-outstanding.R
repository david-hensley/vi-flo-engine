################################################################################
# Has the weekly job run this week? - start.R's line, the to-do's, and
# run_weekly_job()
################################################################################

vi <- function(x) as.POSIXct(x, tz = "America/St_Thomas")
log_of <- function(started, status = "ok") {
  data.frame(run_id = as.character(seq_along(started)), job = rep("zentra_download", length(started)),
             status = rep(status, length(started)),
             started_utc = format(as.POSIXct(started, tz = "America/St_Thomas"), "%Y-%m-%d %H:%M:%S", tz = "UTC"),
             stringsAsFactors = FALSE)
}

test_that("Monday from 7:45 the job is outstanding until a run has fetched", {
  last_week <- log_of("2026-12-07 03:43:00")
  expect_false(weekly_job_outstanding(vi("2026-12-14 07:00:00"), last_week)$outstanding)
  expect_true(weekly_job_outstanding(vi("2026-12-14 08:00:00"), last_week)$outstanding)
  expect_true(weekly_job_outstanding(vi("2026-12-17 12:00:00"), last_week)$outstanding)
  ran <- log_of(c("2026-12-07 03:43:00", "2026-12-15 09:00:00"))
  expect_false(weekly_job_outstanding(vi("2026-12-17 12:00:00"), ran)$outstanding)
})

test_that("a run in the 4 days before Monday counts for the week; an older one does not", {
  expect_false(weekly_job_outstanding(vi("2026-12-14 09:00:00"), log_of("2026-12-12 10:00:00"))$outstanding)
  expect_true(weekly_job_outstanding(vi("2026-12-14 09:00:00"), log_of("2026-12-09 10:00:00"))$outstanding)
})

test_that("a run that failed does not count; one with problems does", {
  expect_true(weekly_job_outstanding(vi("2026-12-14 09:00:00"), log_of("2026-12-14 03:00:00", "failed"))$outstanding)
  expect_false(weekly_job_outstanding(vi("2026-12-14 09:00:00"), log_of("2026-12-14 03:00:00", "partial"))$outstanding)
})

test_that("no runs at all is outstanding, with no last run", {
  o <- weekly_job_outstanding(vi("2026-12-14 09:00:00"), log_of(character(0))[0, ])
  expect_true(o$outstanding)
  expect_true(is.na(o$last))
})

test_that("run_weekly_job() names every way to start it, and starts nothing", {
  local_test_root()
  out <- paste(capture.output(run_weekly_job()), collapse = "\n")
  expect_match(out, "engine@vi-flo.org")
  expect_match(out, "run weekly")
  expect_match(out, "Run workflow")
  expect_match(out, "run_download.bat")
})

test_that("the to-do says so at the desk, but not while the job itself runs", {
  local_test_root()
  real <- weekly_job_outstanding
  assign("weekly_job_outstanding", function(...) list(outstanding = TRUE, last = vi("2026-12-07 03:43:00")), envir = globalenv())
  withr::defer(assign("weekly_job_outstanding", real, envir = globalenv()))
  todo <- get_network_todo()
  expect_true(any(todo$type == "weekly job" & grepl("run_weekly_job", todo$issue)))
  withr::local_options(viflo.publish_products = TRUE)
  expect_false(any(get_network_todo()$type == "weekly job"))
})
