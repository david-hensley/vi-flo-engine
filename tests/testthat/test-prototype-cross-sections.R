# The prototype's cross sections, brought in by
# tools/migrations/import_prototype_cross_sections_v2.10.R. Delete this file
# with the migration once it has been applied and released.

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/import_prototype_cross_sections_v2.10.R"))

#' A small gutsurveys.csv: rod readings in feet, a larger reading lower ground
proto_fixture <- function() {
  row <- function(site, rep, bank, dist, alt) {
    data.frame(site = site, rep = rep, bank = bank, dist = dist, alt = alt, stringsAsFactors = FALSE)
  }
  rbind(
    # TR1: capped on both banks at the same reading, distances worked out
    row("TR1", 1, "right", 24.18856358, -11.28406278),
    row("TR1", 1, "right", 2.0, 3.0), row("TR1", 1, "right", 1.0, 4.0),
    row("TR1", 1, "left", 0, 5.0), row("TR1", 1, "left", 1.5, 4.5), row("TR1", 1, "left", 3.0, 2.0),
    row("TR1", 1, "left", 11.11104697, -11.28406278),
    # RB: a point worked out INSIDE the right bank's last shot - dropped
    row("RB", 1, "left", 3.0, 2.0), row("RB", 1, "left", 0, 5.0),
    row("RB", 1, "right", 1.0, 4.0), row("RB", 1, "right", 4.272121495, 2.5),
    row("RB", 1, "right", 4.361, 1.4),
    # FB: the left bank's top is a real shot; the right bank's matching point,
    # worked out and outside its last shot, is extended
    row("FB", 1, "left", 3.822, -0.687391641), row("FB", 1, "left", 1.0, 3.0),
    row("FB", 1, "left", 0, 5.4), row("FB", 1, "right", 1.0, 4.0),
    row("FB", 1, "right", 4.139, 1.30998407), row("FB", 1, "right", 5.660476296, -0.687391641),
    # Left out
    row("River", 1, "left", 1, 1), row("Adventure", 1, "left", 1, 1), row("Bethlehem", 1, "left", 1, 1)
  )
}
write_fixture <- function() {
  f <- tempfile(fileext = ".csv")
  utils::write.csv(proto_fixture(), f, row.names = FALSE)
  f
}

test_that("worked-out and closing points are told from shots, and placed by where they lie", {
  p <- proto_classify(proto_fixture()[proto_fixture()$site %in% names(PROTO_STATIONS), ])
  kind <- function(site, dist) p$kind[p$site == site & abs(p$dist - dist) < 1e-6]
  expect_equal(kind("TR1", 24.18856358), "extended")
  expect_equal(kind("TR1", 11.11104697), "extended")
  expect_equal(kind("TR1", 2.0), "measured")
  expect_equal(kind("RB", 4.272121495), "dropped")
  expect_equal(kind("RB", 4.361), "measured")
  expect_equal(kind("FB", 3.822), "measured")
  expect_equal(kind("FB", 5.660476296), "extended")
  expect_equal(kind("FB", 4.139), "measured")
})

test_that("a station's rows: left bank negative, feet to meters, each section from its own thalweg", {
  p <- proto_classify(proto_fixture()[proto_fixture()$site == "TR1", ])
  r <- proto_rows(p, "tr1_hydro")
  expect_length(cross_section_problems(r), 0)
  expect_equal(r$offset_m, c(-11.11104697, -3, -1.5, 0, 1, 2, 24.18856358))
  # The lowest shot - reading 5.0 ft at the tripod - is the zero
  expect_equal(r$height_m[r$offset_m == 0], 0)
  expect_equal(r$height_m[r$offset_m == -3], (5 - 2) * 0.3048)
  expect_equal(r$point_type, c("extended", rep("measured", 5), "extended"))
  expect_equal(unique(r$date_is), "on_or_before")
  expect_equal(unique(r$measured_on), as.Date("2023-09-03"))
  expect_equal(unique(r$method), "level")
  expect_equal(r$notes[1], "left bank")
})

test_that("Fish Bay's banks are mirrored, and its notes say which bank the file had", {
  p <- proto_classify(proto_fixture()[proto_fixture()$site == "FB", ])
  r <- proto_rows(p, "fb2_hydro")
  expect_length(cross_section_problems(r), 0)
  # The file's left-bank top at 3.822 m is the right bank's
  expect_equal(r$offset_m[r$notes == "right bank (left in the file)"], c(0, 1.0, 3.822))
  expect_equal(r$offset_m[r$notes == "left bank (right in the file)"], c(-5.660476296, -4.139, -1.0))
  expect_equal(r$offset_m[r$point_type == "extended"], -5.660476296)
  expect_true(all(grepl("in the file\\)$", r$notes)))
})

test_that("the dry run writes nothing and names what it leaves out", {
  local_test_root()
  f <- write_fixture()
  out <- paste(capture.output(import_prototype_cross_sections(f)), collapse = "\n")
  expect_match(out, "tr1_hydro +<- TR1 +1 section, 5 points measured, 2 extended, 0 dropped")
  expect_match(out, "rb2_hydro +<- RB +1 section, 4 points measured, 0 extended, 1 dropped")
  expect_match(out, "Left out: River, Adventure, Bethlehem")
  expect_match(out, "3 survey file\\(s\\) to write, and the raw file")
  expect_false(dir.exists(cross_section_dir(create = FALSE)) &&
                 length(list.files(cross_section_dir(create = FALSE))) > 0)
})

test_that("applied, it writes one survey per station and the raw file, and again does nothing", {
  local_test_root()
  f <- write_fixture()
  capture.output(r <- import_prototype_cross_sections(f, dry_run = FALSE))
  expect_true(r)
  dir <- cross_section_dir()
  expect_setequal(list.files(dir), c("prototype_gutsurveys.csv", "tr1_hydro_cross_sections_rod_20230903.csv",
                                     "rb2_hydro_cross_sections_rod_20230903.csv", "fb2_hydro_cross_sections_rod_20230903.csv"))
  expect_equal(unname(tools::md5sum(file.path(dir, "prototype_gutsurveys.csv"))), unname(tools::md5sum(f)))

  x <- read_cross_sections()
  expect_setequal(unique(x$station_id), c("tr1_hydro", "rb2_hydro", "fb2_hydro"))
  expect_true(all(x$point_type == "measured"))
  expect_equal(nrow(read_cross_sections(extended = TRUE)) - nrow(x), 3)

  out <- paste(capture.output(import_prototype_cross_sections(f, dry_run = FALSE)), collapse = "\n")
  expect_match(out, "already there")
  expect_match(out, "0 survey file\\(s\\) written")
})

test_that("a survey file already there with different content stops it, nothing written", {
  local_test_root()
  f <- write_fixture()
  dir <- cross_section_dir()
  other <- proto_rows(proto_classify(proto_fixture()[proto_fixture()$site == "TR1", ]), "tr1_hydro")
  other$height_m[other$point_type == "measured" & other$height_m > 0] <-
    other$height_m[other$point_type == "measured" & other$height_m > 0] + 0.5
  expect_true(write_cross_sections(other, file.path(dir, "tr1_hydro_cross_sections_rod_20230903.csv")))
  out <- paste(capture.output(r <- import_prototype_cross_sections(f, dry_run = FALSE)), collapse = "\n")
  expect_false(r)
  expect_match(out, "DIFFERS")
  expect_equal(list.files(dir), "tr1_hydro_cross_sections_rod_20230903.csv")
})

test_that("a file that is not gutsurveys.csv is refused", {
  local_test_root()
  f <- tempfile(fileext = ".csv")
  writeLines("a,b\n1,2", f)
  expect_error(import_prototype_cross_sections(f), "Not gutsurveys.csv")
  expect_error(import_prototype_cross_sections(tempfile()), "path to the prototype")
})
