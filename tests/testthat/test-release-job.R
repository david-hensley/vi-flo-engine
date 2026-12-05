# The weekly job run from a release. A stand-in for GitHub is built from a
# bare repository on disk, so the whole handover runs without the network.

#' A bare repository with the given release tags, and an engine folder cloned
#' from it, its origin the bare one - as the real engine folder's is GitHub
#'
#' Each tag's tree holds the real table_functions.R, so the release's schema
#' is the engine's, and a job script that writes what it was given and exits
#' with `status`.
local_fake_github <- function(tags = c("v2.8.1", "v2.9.0"), status = 0L, env = parent.frame()) {
  base <- withr::local_tempdir(.local_envir = env)
  bare <- file.path(base, "github.git")
  work <- file.path(base, "build")
  g <- function(...) {
    r <- system2("git", c("-c", "user.name=test", "-c", "user.email=t@t", ...),
                 stdout = TRUE, stderr = TRUE)
    if (!is.null(attr(r, "status"))) stop(paste(r, collapse = "\n"))
    r
  }
  g("init", "--quiet", "--bare", shQuote(bare))
  g("init", "--quiet", shQuote(work))
  dir.create(file.path(work, "code", "functions"), recursive = TRUE)
  dir.create(file.path(work, "code", "jobs"))
  dir.create(file.path(work, "tools", "download"), recursive = TRUE)
  file.copy(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "code", "functions", "table_functions.R"),
            file.path(work, "code", "functions"))
  writeLines("rem a launch script", file.path(work, "tools", "download", "run_download_job.bat"))
  writeLines("quit(status = 0)", file.path(work, "code", "jobs", "download_job.R"))
  g("-C", shQuote(work), "add", "-A")
  g("-C", shQuote(work), "commit", "--quiet", "-m", "start")
  for (t in tags) {
    writeLines(c(
      paste0("# job script at ", t),
      "out <- file.path(Sys.getenv('VI_FLO_DATA_ROOT'), 'job_ran.txt')",
      "writeLines(c(Sys.getenv('VI_FLO_RELEASE'), Sys.getenv('VI_FLO_ENGINE_ROOT')), out)",
      paste0("quit(status = ", status, ")")),
      file.path(work, "code", "jobs", "download_job.R"))
    g("-C", shQuote(work), "add", "-A")
    g("-C", shQuote(work), "commit", "--quiet", "-m", shQuote(t))
    g("-C", shQuote(work), "tag", t)
  }
  g("-C", shQuote(work), "push", "--quiet", shQuote(bare), "HEAD:refs/heads/main", "--tags")
  engine <- file.path(base, "engine")
  g("clone", "--quiet", shQuote(bare), shQuote(engine))
  list(bare = bare, engine = engine)
}

test_that("the newest release is chosen by number, not by spelling", {
  expect_equal(newest_release(c("v2.9.0", "v2.10.0", "v2.8.1")), "v2.10.0")
  expect_equal(newest_release(c("v2.9.0", "latest", "v3.0.0-rc1", "2.11.0")), "v2.9.0")
  expect_true(is.na(newest_release(character(0))))
})

test_that("the newest release is read from the remote", {
  gh <- local_fake_github(c("v2.8.1", "v2.9.0", "v2.10.0"))
  r <- remote_newest_release(gh$engine)
  expect_true(r$ok)
  expect_equal(r$tag, "v2.10.0")
})

test_that("a remote with no release, or out of reach, is a problem in words", {
  gh <- local_fake_github(character(0))
  r <- remote_newest_release(gh$engine)
  expect_false(r$ok)
  expect_match(r$problem, "no release tag")

  system2("git", c("-C", shQuote(gh$engine), "remote", "set-url", "origin",
                   shQuote(file.path(tempdir(), "nowhere.git"))), stdout = FALSE, stderr = FALSE)
  r <- remote_newest_release(gh$engine)
  expect_false(r$ok)
  expect_match(r$problem, "GitHub could not be reached")
})

test_that("a file missing from the copy is named", {
  gh <- local_fake_github()
  dest <- file.path(withr::local_tempdir(), "copy")
  expect_true(make_release_copy(gh$bare, "v2.9.0", dest)$ok)
  expect_length(release_copy_missing(dest), 0)
  unlink(file.path(dest, "tools", "download", "run_download_job.bat"))
  expect_equal(release_copy_missing(dest), "tools/download/run_download_job.bat")
})

test_that("metadata the release cannot read is caught before the job starts", {
  local_test_root()
  gh <- local_fake_github()
  dest <- file.path(withr::local_tempdir(), "copy")
  make_release_copy(gh$bare, "v2.9.0", dest)
  expect_length(release_schema_problems(dest), 0)

  path <- table_path("surveys")
  s <- read.csv(path, check.names = FALSE, colClasses = "character")
  s$new_column <- ""
  write.csv(s, path, row.names = FALSE)
  p <- release_schema_problems(dest)
  expect_length(p, 1)
  expect_match(p, "surveys.csv: not in the release: new_column")
})

test_that("the job runs from a temporary copy of the newest release, and its status is passed on", {
  root <- local_test_root()
  withr::local_options(viflo.release_settle = 0)
  gh <- local_fake_github(c("v2.8.1", "v2.9.0"), status = 3L)
  engine_before <- Sys.getenv("VI_FLO_ENGINE_ROOT")

  out <- capture.output(status <- run_job_from_release(repo = gh$engine))
  expect_equal(status, 3L)
  ran <- readLines(file.path(root, "job_ran.txt"))
  expect_equal(ran[1], "v2.9.0")
  expect_match(ran[2], "vi-flo-engine_v2.9.0_")
  # The copy is gone, and this session is as it was
  expect_false(dir.exists(ran[2]))
  expect_identical(Sys.getenv("VI_FLO_ENGINE_ROOT"), engine_before)
  expect_identical(Sys.getenv("VI_FLO_RELEASE"), "")
  expect_true(any(grepl("running v2.9.0", out)))
})

test_that("a handover that cannot be made downloads nothing, and says why in the run log and the next session", {
  root <- local_test_root()
  withr::local_options(viflo.release_settle = 0)
  gh <- local_fake_github(character(0))
  out <- capture.output(status <- run_job_from_release(repo = gh$engine))
  expect_equal(status, 1L)
  expect_false(file.exists(file.path(root, "job_ran.txt")))
  expect_match(paste(out, collapse = "\n"), "Nothing was downloaded this week")

  run <- read_table("run_log", remember = FALSE)
  expect_equal(run$status[nrow(run)], "failed")
  expect_match(run$message[nrow(run)], "^Not run: GitHub has no release tag")

  report <- capture.output(print_session_status(
    list(engine = list(available = FALSE), run = last_run(), box = NULL)))
  expect_true(any(grepl("failed", report)))
  expect_true(any(grepl("Not run: GitHub has no release tag", report)))
})

test_that("a file removed from the copy stops the run, named as possibly antivirus", {
  root <- local_test_root()
  withr::local_options(viflo.release_settle = 0)
  gh <- local_fake_github()
  # Stand in for Defender: the copy is made, then one file is taken from it
  real_make <- make_release_copy
  assign("make_release_copy", function(url, tag, dest) {
    r <- real_make(url, tag, dest)
    unlink(file.path(dest, "tools", "download", "run_download_job.bat"))
    r
  }, envir = globalenv())
  withr::defer(assign("make_release_copy", real_make, envir = globalenv()))

  out <- capture.output(status <- run_job_from_release(repo = gh$engine))
  expect_equal(status, 1L)
  expect_false(file.exists(file.path(root, "job_ran.txt")))
  run <- read_table("run_log", remember = FALSE)
  expect_match(run$message[nrow(run)], "possibly removed by antivirus: tools/download/run_download_job.bat")
})

test_that("a build names its release when it has one, and nothing when run by hand", {
  withr::local_envvar(VI_FLO_RELEASE = "v2.9.0")
  expect_equal(build_release(), "v2.9.0")
  withr::local_envvar(VI_FLO_RELEASE = "")
  expect_equal(build_release(), "")
  expect_false(running_from_release())
})

test_that("check_only makes and checks the copy, then stops: nothing run, nothing logged", {
  root <- local_test_root()
  withr::local_options(viflo.release_settle = 0)
  gh <- local_fake_github()
  out <- capture.output(status <- run_job_from_release(repo = gh$engine, check_only = TRUE))
  expect_equal(status, 0L)
  expect_false(file.exists(file.path(root, "job_ran.txt")))
  expect_match(paste(out, collapse = "\n"), "the job would run v2.9.0")
  expect_equal(nrow(read_table("run_log", remember = FALSE)), 0)

  # A failure in check_only is said, not logged as a missed week
  gh2 <- local_fake_github(character(0))
  out <- capture.output(status <- run_job_from_release(repo = gh2$engine, check_only = TRUE))
  expect_equal(status, 1L)
  expect_false(any(grepl("Nothing was downloaded", out)))
  expect_equal(nrow(read_table("run_log", remember = FALSE)), 0)
})


#### A migration that reshapes a table waits for its release ####

local_tagged_engine <- function(columns, tag = "v9.1.0", env = parent.frame()) {
  repo <- normalizePath(tempfile("viflo-engine-"), winslash = "/", mustWork = FALSE)
  dir.create(file.path(repo, "code", "functions"), recursive = TRUE)
  withr::defer(unlink(repo, recursive = TRUE, force = TRUE), envir = env)
  cols <- paste0(columns, ' = "character"', collapse = ", ")
  writeLines(paste0("TABLE_SCHEMA <- list(surveys = list(columns = list(", cols, ")))"),
             file.path(repo, "code", "functions", "table_functions.R"))
  g <- function(...) system2("git", c("-C", shQuote(repo), "-c", "user.name=t", "-c", "user.email=t@t", ...),
                             stdout = FALSE, stderr = FALSE)
  g("init", "--quiet"); g("add", "--all"); g("commit", "--quiet", "-m", "x"); g("tag", tag)
  repo
}

test_that("a reshaping migration runs only once the newest release reads the new columns", {
  skip_if(Sys.which("git") == "", "git is not installed")
  now <- list(surveys = list(columns = list(a = "character", b = "character", c = "character")))

  repo <- local_tagged_engine(c("a", "b"))
  expect_error(require_released_schema("surveys", repo, now), "v9.1.0.*does not yet read.*surveys")

  repo <- local_tagged_engine(c("a", "b", "c"))
  expect_equal(require_released_schema("surveys", repo, now), "v9.1.0")
  expect_error(require_released_schema("nonesuch", repo, now), "Not a table")
})
