# Metadata in git: the move, the sync, and what Box leaves alone. GitHub is a
# bare repository in a temporary folder; the two machines are two folders.

skip_if(Sys.which("git") == "", "git is not installed")

# Two machines' metadata folders holding the same tables, and an empty remote
local_two_machines <- function(env = parent.frame()) {
  base <- normalizePath(tempfile("viflo-git-"), winslash = "/", mustWork = FALSE)
  dir.create(base)
  withr::defer(unlink(base, recursive = TRUE, force = TRUE), envir = env)
  remote <- file.path(base, "remote.git")
  system2("git", c("init", "--quiet", "--bare", "--initial-branch=main", shQuote(remote)))
  machines <- file.path(base, c("laptop", "desktop"))
  for (m in machines) {
    dir.create(m)
    file.copy(fixture_path(c("device_metadata.csv", "maintenance_log.csv", "download_log.csv")), m)
    dir.create(file.path(m, "backups"))
    writeLines("old", file.path(m, "backups", "maintenance_log_20261101_000000.csv"))
  }
  list(remote = remote, laptop = machines[1], desktop = machines[2])
}

append_line <- function(dir, file, line) {
  cat(line, "\n", file = file.path(dir, file), append = TRUE, sep = "")
}

remote_log <- function(remote) {
  system2("git", c("--git-dir", shQuote(remote), "log", "--format=%s", "main"), stdout = TRUE)
}


test_that("the first machine commits its tables and pushes them, backups left out", {
  m <- local_two_machines()
  capture.output(r <- metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  expect_equal(r, "first")
  expect_true(metadata_in_git(m$laptop))
  expect_length(remote_log(m$remote), 1)
  tracked <- meta_git(c("ls-files"), m$laptop)$out
  expect_setequal(tracked, c(".gitattributes", ".gitignore", "device_metadata.csv",
                             "download_log.csv", "maintenance_log.csv"))
  expect_equal(readLines(file.path(m$laptop, ".gitattributes")), metadata_gitattributes())
  expect_equal(metadata_changed_files(m$laptop), character(0))
})

test_that("the second machine joins, keeping what it changed since the move", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))

  # The laptop logs a visit and quits the manager; the desktop's job, still
  # on Box, logs a download
  append_line(m$laptop, "maintenance_log.csv", "laptop-visit")
  capture.output(s <- metadata_sync("Metadata manager on laptop: 1 entry", m$laptop))
  expect_equal(s$status, "ok")
  append_line(m$desktop, "download_log.csv", "desktop-download")

  capture.output(r <- metadata_adopt(url = m$remote, repo = m$desktop, dry_run = FALSE))
  expect_equal(r, "joined")
  expect_true(any(grepl("laptop-visit", readLines(file.path(m$desktop, "maintenance_log.csv")))))
  expect_true(any(grepl("desktop-download", readLines(file.path(m$desktop, "download_log.csv")))))
  expect_length(remote_log(m$remote), 3)

  # And the laptop pulls the desktop's change on its next sync
  capture.output(s <- metadata_sync("nothing", m$laptop))
  expect_equal(s$pulled, 1L)
  expect_true(any(grepl("desktop-download", readLines(file.path(m$laptop, "download_log.csv")))))
})

test_that("each commit names its files, and a session's entries", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  append_line(m$laptop, "maintenance_log.csv", "x")
  rows <- data.frame(field_visit_date = "2026-11-29", station_id = "fb2_hydro",
                     action_type = "flow_measurement")
  msg <- metadata_session_message(rows)
  expect_match(msg[1], "Metadata manager on .*: 1 entry$")
  expect_equal(msg[3], "2026-11-29 fb2_hydro flow_measurement")
  capture.output(metadata_sync(msg, m$laptop))
  body <- system2("git", c("--git-dir", shQuote(m$remote), "log", "-1", "--format=%B", "main"),
                  stdout = TRUE)
  expect_true("2026-11-29 fb2_hydro flow_measurement" %in% body)
  expect_true("  maintenance_log.csv" %in% body)
})

test_that("two machines changing the same table stop, losing nothing", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  capture.output(metadata_adopt(url = m$remote, repo = m$desktop, dry_run = FALSE))
  append_line(m$laptop, "maintenance_log.csv", "laptop-visit")
  capture.output(metadata_sync("laptop", m$laptop))
  append_line(m$desktop, "maintenance_log.csv", "desktop-visit")

  capture.output(s <- metadata_sync("desktop", m$desktop))
  expect_equal(s$status, "conflict")
  expect_equal(s$conflicts, "maintenance_log.csv")
  # The desktop's change is kept, committed, and not sent
  expect_true(any(grepl("desktop-visit", readLines(file.path(m$desktop, "maintenance_log.csv")))))
  expect_false(dir.exists(file.path(m$desktop, ".git", "rebase-merge")))
  expect_equal(metadata_changed_files(m$desktop), character(0))
  expect_length(remote_log(m$remote), 2)
})

test_that("rows both sides added to a log are all kept, without stopping", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  capture.output(metadata_adopt(url = m$remote, repo = m$desktop, dry_run = FALSE))
  append_line(m$laptop, "download_log.csv", "laptop-offload")
  capture.output(metadata_sync("laptop", m$laptop))
  append_line(m$desktop, "download_log.csv", "job-download")
  capture.output(s <- metadata_sync("job", m$desktop))
  expect_equal(s$status, "ok")
  lines <- readLines(file.path(m$desktop, "download_log.csv"))
  expect_true(all(c("laptop-offload", "job-download") %in% lines))
})

test_that("a conflict is resolved by choosing, here keeping every row either has", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  capture.output(metadata_adopt(url = m$remote, repo = m$desktop, dry_run = FALSE))
  add_visit <- function(dir, date) {
    p <- file.path(dir, "maintenance_log.csv")
    t <- read_table("maintenance_log", path = p, remember = FALSE)
    row <- t[1, ]; row$field_visit_date <- date
    write_table("maintenance_log", rbind(t, row), path = p, guard = FALSE)
  }
  add_visit(m$laptop, "2026-12-01"); capture.output(metadata_sync("laptop", m$laptop))
  add_visit(m$desktop, "2026-12-02")
  capture.output(s <- metadata_sync("desktop", m$desktop))
  expect_equal(s$status, "conflict")

  r <- with_inputs("3", resolve_conflict(repo = m$desktop))
  expect_equal(r$value, "resolved")
  dates <- read_table("maintenance_log", path = file.path(m$desktop, "maintenance_log.csv"),
                      remember = FALSE)$field_visit_date
  expect_true(all(c("2026-12-01", "2026-12-02") %in% as.character(dates)))
  capture.output(s <- metadata_sync("after", m$laptop))
  expect_equal(s$status, "ok")
  expect_equal(s$pulled, 2L)                          # the desktop's commit and the join

  # Stopped partway, nothing changes
  add_visit(m$laptop, "2026-12-03"); capture.output(metadata_sync("laptop", m$laptop))
  add_visit(m$desktop, "2026-12-04"); capture.output(metadata_sync("desktop", m$desktop))
  r <- with_inputs("q", resolve_conflict(repo = m$desktop))
  expect_equal(r$value, "stopped")
  expect_false(file.exists(file.path(m$desktop, ".git", "MERGE_HEAD")))
})

test_that("offline, the commit is kept and goes with the next sync", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  meta_git(c("remote", "set-url", "origin", shQuote(file.path(dirname(m$remote), "gone.git"))), m$laptop)
  append_line(m$laptop, "maintenance_log.csv", "offline-visit")
  capture.output(s <- metadata_sync("offline", m$laptop))
  expect_equal(s$status, "offline")
  expect_equal(metadata_changed_files(m$laptop), character(0))

  meta_git(c("remote", "set-url", "origin", shQuote(m$remote)), m$laptop)
  capture.output(s <- metadata_sync("back", m$laptop))
  expect_equal(s$status, "ok")
  expect_equal(s$pushed, 1L)
  expect_length(remote_log(m$remote), 2)
})

test_that("a folder not in git is left alone", {
  m <- local_two_machines()
  capture.output(s <- metadata_sync("anything", m$laptop))
  expect_equal(s$status, "not_in_git")
  expect_false(dir.exists(file.path(m$laptop, ".git")))
  expect_true(is.na(metadata_commit_id(m$laptop)))
})

test_that("the commit id says when the tables differ from it", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  id <- metadata_commit_id(m$laptop)
  expect_match(id, "^[0-9a-f]{7,}$")
  append_line(m$laptop, "maintenance_log.csv", "x")
  expect_equal(metadata_commit_id(m$laptop), paste0(id, "-dirty"))
})

test_that("a refused push is said with git's reason, not its progress meters", {
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  # The remote refuses every push from now on, as a server would
  hook <- file.path(m$remote, "hooks", "pre-receive")
  writeLines(c("#!/bin/sh", "echo 'refused: no write access' >&2", "exit 1"), hook)
  Sys.chmod(hook, "755")
  skip_if(.Platform$OS.type == "windows", "the refusing hook is a shell script")
  append_line(m$laptop, "maintenance_log.csv", "laptop-visit")
  out <- capture.output(s <- metadata_sync("A visit", m$laptop))
  expect_equal(s$status, "unpushed")
  expect_true(any(grepl("refused: no write access", s$detail)))
  expect_true(any(grepl("refused: no write access", out)))
})

test_that("a push's progress meters are dropped and its reason kept", {
  out <- c("Uploading LFS objects:   0% (0/11), 0 B | 0 B/s\rUploading LFS objects:   0% (0/11), 0 B | 0 B/s, done.",
           "batch response: Authorization error.",
           "error: failed to push some refs to 'https://huggingface.co/datasets/VI-FLO/vi-flo-engine-device-data'")
  expect_equal(push_error_lines(out),
               c("batch response: Authorization error.",
                 "error: failed to push some refs to 'https://huggingface.co/datasets/VI-FLO/vi-flo-engine-device-data'"))
  expect_equal(push_error_lines(character(0)), "(git gave no reason)")
})

test_that("a push refused for a missing upload is sent again, once, and goes", {
  skip_if(.Platform$OS.type == "windows", "the refusing hook is a shell script")
  m <- local_two_machines()
  capture.output(metadata_adopt(url = m$remote, repo = m$laptop, dry_run = FALSE))
  # Refuses the first push as Hugging Face did on 7 December, then accepts
  flag <- file.path(m$remote, "refused-once")
  hook <- file.path(m$remote, "hooks", "pre-receive")
  writeLines(c("#!/bin/sh",
               paste0("if [ ! -f '", flag, "' ]; then touch '", flag, "'; ",
                      "echo 'No file uploaded for oid: 3f8e8118' >&2; exit 1; fi"),
               "exit 0"), hook)
  Sys.chmod(hook, "755")
  append_line(m$laptop, "maintenance_log.csv", "laptop-visit")
  out <- capture.output(s <- metadata_sync("A visit", m$laptop))
  expect_equal(s$status, "ok")
  expect_true(any(grepl("sending them again", out)))
})
