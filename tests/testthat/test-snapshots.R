# Offline snapshots: made, checked, restored, pruned, and due.

skip_if(!nzchar(Sys.which("rclone")), "rclone is not installed")
skip_if(Sys.which("git") == "", "git is not installed")

local_engine_repo <- function(env = parent.frame()) {
  repo <- normalizePath(tempfile("viflo-engine-"), winslash = "/", mustWork = FALSE)
  dir.create(repo)
  withr::defer(unlink(repo, recursive = TRUE, force = TRUE), envir = env)
  g <- function(...) system2("git", c("-C", shQuote(repo), "-c", "user.name=t", "-c", "user.email=t@t", ...),
                             stdout = FALSE, stderr = FALSE)
  g("init", "--quiet"); writeLines("x", file.path(repo, "README.md"))
  g("add", "--all"); g("commit", "--quiet", "-m", "x"); g("tag", "v9.1.0")
  repo
}

test_that("a snapshot holds the data, the engine with its tags, and is checked and logged", {
  root <- local_test_root(); engine <- local_engine_repo()
  drive <- withr::local_tempdir()
  dir.create(file.path(root, "internal/device-data/zentra/z6-1"), recursive = TRUE)
  writeLines("readings", file.path(root, "internal/device-data/zentra/z6-1/z6-1_a_raw.rds"))
  meta <- wds("meta_internal")                                     # the metadata, a repository
  mg <- function(...) system2("git", c("-C", shQuote(meta), "-c", "user.name=t", "-c", "user.email=t@t", ...),
                              stdout = FALSE, stderr = FALSE)
  mg("init", "--quiet"); mg("add", "--all"); mg("commit", "--quiet", "-m", "tables")
  dir.create(file.path(root, "photos/.git"))                       # never copied
  writeLines("x", file.path(root, "photos/.git/HEAD"))

  capture.output(snap <- make_snapshot(paste0(drive, "/"), engine = engine))     # "D:/", as typed
  expect_match(basename(snap), paste0("^vi-flo_v9\\.1\\.0_", format(Sys.Date()), "$"))
  expect_true(file.exists(file.path(snap, "data/internal/device-data/zentra/z6-1/z6-1_a_raw.rds")))
  expect_false(dir.exists(file.path(snap, "data/photos/.git")))
  expect_false(file.exists(file.path(snap, "data/datamap_engine.csv")))
  expect_true(file.exists(file.path(snap, "engine.bundle")))
  expect_equal(read_table("snapshot_log")$release, "v9.1.0")
  expect_null(snapshot_due(newest = "v9.1.0"))
  expect_match(snapshot_due(newest = "v9.2.0"), "none since v9.2.0 was tagged")
  expect_match(snapshot_due(today = Sys.Date() + 45, newest = "v9.1.0"), "45 days ago")

  capture.output(expect_true(check_snapshot(snap)))
  writeLines("tampered", file.path(snap, "data/internal/device-data/zentra/z6-1/z6-1_a_raw.rds"))
  expect_error(capture.output(check_snapshot(snap)), "do not match")

  to <- file.path(withr::local_tempdir(), "restored")
  writeLines("readings", file.path(snap, "data/internal/device-data/zentra/z6-1/z6-1_a_raw.rds"))
  capture.output(restore_snapshot(snap, to))
  expect_true(file.exists(file.path(to, "data/internal/device-data/zentra/z6-1/z6-1_a_raw.rds")))
  expect_true(file.exists(file.path(to, "engine/README.md")))
  expect_true(dir.exists(file.path(to, "data/metadata/internal/.git")))     # its history back
  expect_true(file.exists(file.path(to, "data/metadata/internal/maintenance_log.csv")))
})

test_that("an unfinished snapshot is picked up, a finished one never touched", {
  root <- local_test_root(); engine <- local_engine_repo()
  drive <- withr::local_tempdir()
  writeLines("readings", file.path(root, "internal/a.rds"))
  name <- paste0("vi-flo_v9.1.0_", format(Sys.Date()))
  dir.create(file.path(drive, "VI-FLO snapshots", name, "data"), recursive = TRUE)   # stopped mid-copy
  capture.output(snap <- make_snapshot(drive, engine = engine))
  expect_equal(basename(snap), name)
  expect_true(file.exists(file.path(snap, "snapshot.txt")))
  capture.output(again <- make_snapshot(drive, engine = engine))
  expect_equal(basename(again), paste0(name, "_2"))
})

test_that("snapshots over 24 months old go, never the newest", {
  home <- withr::local_tempdir()
  for (d in c("2024-11-01", "2025-01-10", "2026-12-01")) dir.create(file.path(home, paste0("vi-flo_v2.9.0_", d)))
  gone <- prune_snapshots(home, today = as.Date("2026-12-06"))
  expect_equal(gone, "vi-flo_v2.9.0_2024-11-01")
  dir.create(file.path(withr::local_tempdir(), "x"))
  lone <- withr::local_tempdir(); dir.create(file.path(lone, "vi-flo_v1.0.0_2020-01-01"))
  expect_length(prune_snapshots(lone), 0)
})

test_that("with none made, the to-do says so", {
  local_test_root()
  expect_match(snapshot_due(newest = "v2.11.0"), "none made yet")
})
