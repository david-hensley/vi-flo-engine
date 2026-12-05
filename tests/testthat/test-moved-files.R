# Moves, renames and deletions carried across Box by the record in
# data/moved_files.csv. "Box" here is a second local folder: rclone treats a
# plain path as a remote the same way.

skip_if(!nzchar(Sys.which("rclone")), "rclone is not installed")

sha1_of <- function(path) unname(rclone_sha1s(dirname(path))[basename(path)])

#' A data root and a stand-in for Box, each a temporary folder
two_sides <- function() {
  here <- tempfile("here-"); box <- tempfile("box-")
  dir.create(file.path(here, "s", "slope"), recursive = TRUE)
  dir.create(file.path(box, "s", "slope"), recursive = TRUE)
  list(here = here, box = box)
}
put <- function(root, path, text) {
  dir.create(dirname(file.path(root, path)), recursive = TRUE, showWarnings = FALSE)
  writeLines(text, file.path(root, path))
}
move_row <- function(old, new, sha1) {
  data.frame(old_path = old, new_path = new, sha1 = sha1, moved_on = "2026-11-29", by = "test",
             stringsAsFactors = FALSE)
}

test_that("the record in the repo reads, every row a path and a checksum", {
  m <- read_moved_files()
  expect_true(nrow(m) > 0)
  expect_true(all(nzchar(m$old_path)))
  expect_true(all(grepl("^[0-9a-f]{40}$", m$sha1)))
  expect_false(any(m$old_path == m$new_path))
})

test_that("an old copy goes, here and on Box, once its new copy is found with the same bytes", {
  s <- two_sides()
  put(s$here, "s/slope/new.txt", "fall"); put(s$box, "s/slope/new.txt", "fall")
  put(s$here, "s/old.txt", "fall");       put(s$box, "s/old.txt", "fall")
  h <- sha1_of(file.path(s$here, "s/old.txt"))
  out <- NULL
  capture.output(out <- apply_moved_files(s$here, s$box, moves = move_row("s/old.txt", "s/slope/new.txt", h)))
  expect_equal(out$here, "s/old.txt"); expect_equal(out$box, "s/old.txt")
  expect_false(file.exists(file.path(s$here, "s/old.txt")))
  expect_false(file.exists(file.path(s$box, "s/old.txt")))
  expect_true(file.exists(file.path(s$here, "s/slope/new.txt")))
})

test_that("the other machine's old copy goes even before it has pulled the new one", {
  s <- two_sides()
  put(s$box, "s/slope/new.txt", "fall")       # the laptop pushed it; not here yet
  put(s$here, "s/old.txt", "fall")
  h <- sha1_of(file.path(s$here, "s/old.txt"))
  capture.output(out <- apply_moved_files(s$here, s$box, moves = move_row("s/old.txt", "s/slope/new.txt", h)))
  expect_equal(out$here, "s/old.txt")
  expect_false(file.exists(file.path(s$here, "s/old.txt")))
})

test_that("nothing goes while the new copy is missing, or when the old copy is not what was recorded", {
  s <- two_sides()
  put(s$here, "s/old.txt", "fall")
  h <- sha1_of(file.path(s$here, "s/old.txt"))
  capture.output(out <- apply_moved_files(s$here, s$box, moves = move_row("s/old.txt", "s/slope/new.txt", h)))
  expect_true(file.exists(file.path(s$here, "s/old.txt")))
  expect_match(out$left, "new copy not found yet")

  put(s$here, "s/slope/new.txt", "fall")
  put(s$here, "s/old.txt", "something else")
  capture.output(out <- apply_moved_files(s$here, s$box, moves = move_row("s/old.txt", "s/slope/new.txt", h)))
  expect_true(file.exists(file.path(s$here, "s/old.txt")))
  expect_match(out$left, "other content than recorded")
})

test_that("a recorded deletion goes only with matching bytes; a dry run changes nothing; files not recorded are never touched", {
  s <- two_sides()
  put(s$here, "s/script.R", "x <- 1"); put(s$box, "s/script.R", "x <- 1")
  put(s$here, "s/unrecorded.txt", "x <- 1")
  h <- sha1_of(file.path(s$here, "s/script.R"))
  capture.output(out <- apply_moved_files(s$here, s$box, dry_run = TRUE, moves = move_row("s/script.R", "", h)))
  expect_equal(out$here, "s/script.R")
  expect_true(file.exists(file.path(s$here, "s/script.R")))

  capture.output(apply_moved_files(s$here, s$box, moves = move_row("s/script.R", "", h)))
  expect_false(file.exists(file.path(s$here, "s/script.R")))
  expect_false(file.exists(file.path(s$box, "s/script.R")))
  expect_true(file.exists(file.path(s$here, "s/unrecorded.txt")))   # same bytes, no row

  out <- NULL
  printed <- capture.output(out <- apply_moved_files(s$here, s$box, quiet = TRUE, moves = move_row("s/script.R", "", h)))
  expect_length(printed, 0)
  expect_length(c(out$here, out$box), 0)
})

test_that("with Box out of reach, the copies here are still cleared and Box is left for next time", {
  s <- two_sides()
  put(s$here, "s/slope/new.txt", "fall"); put(s$here, "s/old.txt", "fall")
  h <- sha1_of(file.path(s$here, "s/old.txt"))
  printed <- capture.output(out <- apply_moved_files(s$here, "nosuchremote:/x",
                                                    moves = move_row("s/old.txt", "s/slope/new.txt", h)))
  expect_false(out$box_checked)
  expect_equal(out$here, "s/old.txt")
  expect_match(paste(printed, collapse = "\n"), "Box could not be listed")
})

test_that("a move made by hand is recorded with the new file's SHA-1, once", {
  s <- two_sides()
  put(s$here, "p/new.jpeg", "photo")
  rec <- tempfile(fileext = ".csv")
  file.copy(moved_files_path(), rec)
  withr::local_envvar(VI_FLO_DATA_ROOT = s$here)
  capture.output(record_moved_file("p/old.jpeg", "p/new.jpeg", path = rec))
  m <- read_moved_files(rec)
  last <- m[nrow(m), ]
  expect_equal(c(last$old_path, last$new_path), c("p/old.jpeg", "p/new.jpeg"))
  expect_equal(last$sha1, sha1_of(file.path(s$here, "p/new.jpeg")))
  out <- capture.output(record_moved_file("p/old.jpeg", "p/new.jpeg", path = rec))
  expect_match(paste(out, collapse = "\n"), "Already recorded")
  expect_equal(nrow(read_moved_files(rec)), nrow(m))
  expect_error(record_moved_file("p/old.jpeg", "p/missing.jpeg", path = rec), "Not found here")
})

test_that("a folder its deletions empty goes too, here and on Box, its parents with it", {
  s <- two_sides()
  for (side in c(s$here, s$box)) {
    put(side, "s/snap/deep/a.csv", "a"); put(side, "s/snap/b.csv", "b")
  }
  ha <- sha1_of(file.path(s$here, "s/snap/deep/a.csv")); hb <- sha1_of(file.path(s$here, "s/snap/b.csv"))
  moves <- rbind(move_row("s/snap/deep/a.csv", "", ha), move_row("s/snap/b.csv", "", hb))
  capture.output(apply_moved_files(s$here, s$box, moves = moves))
  for (side in c(s$here, s$box)) {
    expect_false(dir.exists(file.path(side, "s/snap")))
    expect_true(dir.exists(file.path(side, "s/slope")))      # its neighbor stays
  }
})

test_that("a deletion is recorded with the bytes it had, once", {
  root <- local_test_root()
  rec <- tempfile(fileext = ".csv")
  put(Sys.getenv("VI_FLO_DATA_ROOT"), "backup/snap/a.csv", "a")
  rows <- record_deleted_files("backup/snap/a.csv", by = "test", path = rec)
  expect_equal(nrow(rows), 1)
  m <- read_moved_files(rec)
  expect_equal(m$new_path, "")
  expect_equal(m$sha1, sha1_of(file.path(Sys.getenv("VI_FLO_DATA_ROOT"), "backup/snap/a.csv")))
  record_deleted_files("backup/snap/a.csv", by = "test", path = rec)
  expect_equal(nrow(read_moved_files(rec)), 1)
  expect_error(record_deleted_files("backup/none.csv", path = rec), "Not found here")
})
