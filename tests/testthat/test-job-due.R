################################################################################
# Is the weekly job due? - tools/actions/job_due.R, the first step of every
# run of the weekly job's workflow
################################################################################

withr::with_envvar(c(JOB_DUE_NO_MAIN = "1"),
                   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/actions/job_due.R"), local = TRUE))

vi <- function(x) as.POSIXct(x, tz = "America/St_Thomas")
runs <- function(...) {
  r <- list(...)
  if (!length(r)) return(data.frame(id = character(0), title = character(0),
                                    created = as.POSIXct(character(0)), ran = logical(0)))
  data.frame(id = vapply(r, `[[`, "", "id"), title = vapply(r, `[[`, "", "title"),
             created = do.call(c, lapply(r, `[[`, "created")), ran = vapply(r, `[[`, TRUE, "ran"))
}
monday_1am <- vi("2026-12-14 00:43:00")

test_that("a run started by hand is always due", {
  expect_true(job_due(NULL, vi("2026-12-16 15:00:00"), "workflow_dispatch")$due)
})

test_that("an overnight try runs the job when nothing ran in 4 days", {
  r <- runs(list(id = "1", title = "weekly job", created = vi("2026-12-07 21:41:00"), ran = TRUE))
  expect_true(job_due(r, monday_1am, "schedule")$due)
})

test_that("a full run within 4 days stands the try down - a Saturday press counts for Monday", {
  r <- runs(list(id = "1", title = "weekly job", created = vi("2026-12-12 10:00:00"), ran = TRUE))
  d <- job_due(r, monday_1am, "schedule")
  expect_false(d$due)
  expect_match(d$why, "within 4 days")
})

test_that("an earlier try that ran counts; one that stood down, a check, or this run does not", {
  ran_at_1 <- runs(list(id = "5", title = "weekly job, overnight try", created = vi("2026-12-14 00:43:00"), ran = TRUE))
  expect_false(job_due(ran_at_1, vi("2026-12-14 01:43:00"), "schedule", this_run = "6")$due)
  not_runs <- runs(list(id = "5", title = "weekly job, overnight try", created = vi("2026-12-14 00:43:00"), ran = FALSE),
                   list(id = "4", title = "weekly job, check only", created = vi("2026-12-13 20:00:00"), ran = TRUE),
                   list(id = "6", title = "weekly job, overnight try", created = vi("2026-12-14 01:43:00"), ran = TRUE))
  expect_true(job_due(not_runs, vi("2026-12-14 01:43:00"), "schedule", this_run = "6")$due)
})

test_that("a try GitHub fires late never starts the job", {
  expect_false(job_due(runs(), vi("2026-12-14 06:50:00"), "schedule")$due)
  expect_true(job_due(runs(), vi("2026-12-14 06:40:00"), "schedule")$due)
  expect_match(job_due(runs(), vi("2026-12-15 02:43:00"), "schedule")$why, "not a Monday")
})
