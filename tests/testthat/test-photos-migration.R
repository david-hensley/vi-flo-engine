# The station photos' move out of the metadata, v2.10. Delete this file with
# tools/migrations/migrate_station_photos_v2.10.R once it has been applied on
# every machine. Box is never reached here: every run is box = FALSE.

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
                 "tools/migrations/migrate_station_photos_v2.10.R"))

#' A test root as a machine looked before the move: no station_photos in its
#' datamap, and photos in the old folder
pre_move_root <- function(photos = c("sr1_hydro_2026-03-02.jpg", "bta2_hydro_2026-10-14.jpeg"),
                          env = parent.frame()) {
  root <- local_test_root(env)
  dm_path <- file.path(root, "datamap_engine.csv")
  dm <- read.csv(dm_path, stringsAsFactors = FALSE)
  write.csv(dm[dm$named_path != "station_photos", ], dm_path, row.names = FALSE)
  unlink(file.path(root, "photos"), recursive = TRUE)
  old <- file.path(wds("meta_internal"), "station_photos")
  dir.create(old)
  for (p in photos) writeLines(paste("pixels of", p), file.path(old, p))
  writeLines("thumbnail cache", file.path(old, "Thumbs.db"))
  root
}

old_dir <- function() file.path(wds("meta_internal"), "station_photos")

test_that("a dry run says what it would do and changes nothing", {
  root <- pre_move_root()
  before <- readLines(file.path(root, "datamap_engine.csv"))
  out <- capture.output(plan <- migrate_station_photos(box = FALSE))
  expect_match(paste(out, collapse = "\n"), "would add station_photos")
  expect_match(paste(out, collapse = "\n"), "2 photo\\(s\\) to move, 0 already")
  expect_equal(sort(plan$action), c("move", "move"))
  expect_identical(readLines(file.path(root, "datamap_engine.csv")), before)
  expect_true(dir.exists(old_dir()))
  expect_false(dir.exists(file.path(root, "photos")))
})

test_that("applied, the photos move intact, keep their dates, and the old folder goes", {
  root <- pre_move_root()
  stamp <- as.POSIXct("2026-03-02 15:00:00", tz = "UTC")
  Sys.setFileTime(file.path(old_dir(), "sr1_hydro_2026-03-02.jpg"), stamp)
  capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))

  new <- file.path(root, "photos", "station_photos")
  expect_identical(wds("station_photos"), new)
  expect_setequal(list.files(new), c("sr1_hydro_2026-03-02.jpg", "bta2_hydro_2026-10-14.jpeg"))
  expect_equal(readLines(file.path(new, "sr1_hydro_2026-03-02.jpg")), "pixels of sr1_hydro_2026-03-02.jpg")
  expect_equal(as.numeric(file.mtime(file.path(new, "sr1_hydro_2026-03-02.jpg"))),
               as.numeric(stamp), tolerance = 2)
  expect_false(dir.exists(old_dir()))
  # Every other named path is still where it was
  expect_true(dir.exists(wds("meta_internal")))
})

test_that("run again, it does nothing", {
  root <- pre_move_root()
  capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))
  dm_before <- readLines(file.path(root, "datamap_engine.csv"))
  out <- capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))
  expect_match(paste(out, collapse = "\n"), "already has station_photos")
  expect_match(paste(out, collapse = "\n"), "no old folder - nothing to move")
  expect_identical(readLines(file.path(root, "datamap_engine.csv")), dm_before)
  expect_length(list.files(wds("station_photos")), 2)
})

test_that("on the second machine, photos already arrived from Box are confirmed and the old folder removed", {
  root <- pre_move_root()
  new <- file.path(root, "photos", "station_photos")
  dir.create(new, recursive = TRUE)
  file.copy(file.path(old_dir(), c("sr1_hydro_2026-03-02.jpg", "bta2_hydro_2026-10-14.jpeg")), new)
  out <- capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))
  expect_match(paste(out, collapse = "\n"), "0 photo\\(s\\) to move, 2 already in the new folder")
  expect_false(dir.exists(old_dir()))
  expect_length(list.files(new), 2)
  expect_identical(wds("station_photos"), new)
})

test_that("the same name with different content stops it, with nothing written", {
  root <- pre_move_root()
  new <- file.path(root, "photos", "station_photos")
  dir.create(new, recursive = TRUE)
  writeLines("a different picture", file.path(new, "sr1_hydro_2026-03-02.jpg"))
  dm_before <- readLines(file.path(root, "datamap_engine.csv"))
  out <- capture.output(r <- migrate_station_photos(dry_run = FALSE, box = FALSE))
  expect_false(r)
  expect_match(paste(out, collapse = "\n"), "different content")
  expect_identical(readLines(file.path(root, "datamap_engine.csv")), dm_before)
  expect_true(file.exists(file.path(old_dir(), "bta2_hydro_2026-10-14.jpeg")))
  expect_false(file.exists(file.path(new, "bta2_hydro_2026-10-14.jpeg")))
})

test_that("a machine with no old folder only gains the datamap row", {
  root <- pre_move_root(photos = character(0))
  unlink(old_dir(), recursive = TRUE)
  capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))
  expect_identical(wds("station_photos"), file.path(root, "photos", "station_photos"))
  expect_true(dir.exists(wds("station_photos")))
})

test_that("the exit reminder points at the new folder, and says when a machine has not moved yet", {
  root <- pre_move_root()
  n <- nrow(load_maintenance_log()) - 1   # as if this session wrote one entry
  before <- paste(capture.output(ui_exit_metadata_manager(n)), collapse = "\n")
  expect_match(before, "has not moved its station photos")
  expect_match(before, "migrate_station_photos_v2.10.R", fixed = TRUE)

  capture.output(migrate_station_photos(dry_run = FALSE, box = FALSE))
  # The fixture already has a photo for the visit logged; with it, nothing is asked
  quiet <- paste(capture.output(ui_exit_metadata_manager(n)), collapse = "\n")
  expect_false(grepl("STATION PHOTOS", quiet))
  unlink(file.path(root, "photos", "station_photos", "bta2_hydro_2026-10-14.jpeg"))
  after <- paste(capture.output(ui_exit_metadata_manager(n)), collapse = "\n")
  expect_match(after, file.path(root, "photos", "station_photos"), fixed = TRUE)
  expect_match(after, "One per station, as you found it")
  # bta2_hydro is a paired gauge, and the entry names testb: its photo, lettered b
  expect_match(after, "bta2_hydro_b_2026-10-14.jpg", fixed = TRUE)
  expect_false(grepl("bta2_hydro_a_2026-10-14", after, fixed = TRUE))
})
