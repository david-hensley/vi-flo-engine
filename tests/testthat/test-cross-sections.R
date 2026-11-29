# Cross sections: where they live, the tidy format, reading and drawing them,
# and the migration that tidies the gut survey folder. Delete the
# migration's tests with tools/migrations/tidy_gut_surveys_v2.10.R once it has
# been applied on both machines and released.

#' One section's rows: a V, lowest point at zero, left bank first
xs_section <- function(section, offsets = c(-2, -1, 0, 1, 2), heights = c(1, 0.4, 0, 0.5, 1.2),
                       point_type = "measured", station = "bta2_hydro", date = "2026-10-14",
                       date_is = "exact", method = "laser") {
  data.frame(station_id = station, measured_on = date, date_is = date_is,
             section = as.character(section), point = seq_along(offsets),
             offset_m = offsets, height_m = heights, point_type = point_type,
             method = method, source = "test.txt", notes = NA, stringsAsFactors = FALSE)
}
xs_survey <- function(...) rbind(xs_section(1, ...), xs_section(2, ...), xs_section(3, ...))

test_that("the two survey folders sit side by side under gut_surveys", {
  local_test_root()
  slope <- get_gut_survey_dir()
  xs <- get_gut_survey_dir("cross_sections")
  expect_equal(basename(slope), "slope")
  expect_equal(basename(xs), "cross_sections")
  expect_equal(dirname(slope), dirname(xs))
  expect_equal(basename(dirname(xs)), "gut_surveys")
  expect_true(dir.exists(xs))
  expect_equal(cross_section_dir(), xs)
})

test_that("a survey's tidy file is named like the other surveys", {
  local_test_root()
  expect_equal(cross_section_filename("rb2_hydro", "trupulse", "2026-10-28"),
               "rb2_hydro_cross_sections_trupulse_20261028.csv")
  dir <- cross_section_dir()
  file.create(file.path(dir, "rb2_hydro_cross_sections_trupulse_20261028.csv"))
  expect_equal(cross_section_filename("rb2_hydro", "trupulse", "2026-10-28", dir = dir),
               "rb2_hydro_cross_sections_trupulse_20261028_2.csv")
})

test_that("each section is measured from its own lowest measured point", {
  h <- thalweg_heights(c(5, 3, 4, 10, 9, 12), c(1, 1, 1, 2, 2, 2))
  expect_equal(h, c(2, 0, 1, 1, 0, 3))
  # An extended point below the bed never sets the zero
  h <- thalweg_heights(c(5, 3, 4, 1), c(1, 1, 1, 1), c("measured", "measured", "measured", "extended"))
  expect_equal(h, c(2, 0, 1, -2))
})

test_that("a sound survey has no problems, and each kind of fault is named", {
  ok <- xs_survey()
  expect_length(cross_section_problems(ok), 0)

  expect_match(cross_section_problems(ok[, -1]), "missing column")
  two <- ok; two$station_id[1] <- "rb2_hydro"
  expect_true("more than one station" %in% cross_section_problems(two))
  dates <- ok; dates$measured_on[1] <- "2026-10-15"
  expect_true("more than one date" %in% cross_section_problems(dates))
  vocab <- ok; vocab$point_type[2] <- "guessed"; vocab$method[1] <- "gps"; vocab$date_is[1] <- "about"
  p <- cross_section_problems(vocab)
  expect_true(any(grepl("unknown point_type: guessed", p)))
  expect_true(any(grepl("unknown method: gps", p)))
  expect_true(any(grepl("unknown date_is: about", p)))
  na <- ok; na$height_m[3] <- NA
  expect_true("a missing height_m" %in% cross_section_problems(na))

  few <- xs_section(1, offsets = c(-1, 0, 1, 5), heights = c(1, 0, 1, 3),
                    point_type = c("measured", "measured", "extended", "extended"))
  expect_match(cross_section_problems(few), "fewer than three measured points")
  order <- xs_section(1, offsets = c(-2, 1, 0, 2, 3))
  expect_match(cross_section_problems(order), "not in order across")
  dup <- xs_section(1); dup$point[2] <- 1
  expect_true(any(grepl("a point number used twice", cross_section_problems(dup))))
  floor <- xs_section(1, heights = c(1, 0.4, 0.1, 0.5, 1.2))
  expect_match(cross_section_problems(floor), "lowest measured point is not at zero")
})

test_that("a survey is written once, checked first, and read back as written", {
  local_test_root()
  dir <- cross_section_dir()
  path <- file.path(dir, cross_section_filename("bta2_hydro", "laser", "2026-10-14"))

  bad <- xs_section(1, heights = c(1, 0.4, 0.1, 0.5, 1.2))
  expect_match(write_cross_sections(bad, path), "not at zero")
  expect_false(file.exists(path))

  s <- xs_survey()
  s$section <- rep(c("upstream", "middle", "lower"), each = 5)
  expect_true(write_cross_sections(s, path))
  expect_match(write_cross_sections(s, path), "already exists")

  x <- read_cross_sections()
  expect_equal(nrow(x), 15)
  expect_equal(unique(x$survey), "bta2_hydro_cross_sections_laser_20261014")
  expect_s3_class(x$measured_on, "Date")
  expect_type(x$offset_m, "double")
  expect_type(x$point, "integer")
  expect_equal(sort(unique(x$section)), c("lower", "middle", "upstream"))
  expect_equal(x$height_m[x$section == "middle"], c(1, 0.4, 0, 0.5, 1.2))
})

test_that("extended points are left out unless asked for", {
  local_test_root()
  dir <- cross_section_dir()
  s <- rbind(xs_section(1, offsets = c(-9, -2, -1, 0, 1, 2), heights = c(5, 1, 0.4, 0, 0.5, 1.2),
                        point_type = c("extended", rep("measured", 5)), station = "tr1_hydro",
                        date = "2023-09-03", date_is = "on_or_before", method = "level"),
             xs_section(2, station = "tr1_hydro", date = "2023-09-03", date_is = "on_or_before",
                        method = "level"),
             xs_section(3, station = "tr1_hydro", date = "2023-09-03", date_is = "on_or_before",
                        method = "level"))
  expect_true(write_cross_sections(s, file.path(dir, cross_section_filename("tr1_hydro", "level", "2023-09-03"))))
  expect_true(write_cross_sections(xs_survey(), file.path(dir, cross_section_filename("bta2_hydro", "laser", "2026-10-14"))))

  expect_equal(nrow(read_cross_sections("tr1_hydro")), 15)
  expect_equal(nrow(read_cross_sections("tr1_hydro", extended = TRUE)), 16)
  expect_equal(unique(read_cross_sections("bta2_hydro")$station_id), "bta2_hydro")
  expect_equal(length(unique(read_cross_sections()$survey)), 2)
  expect_equal(nrow(read_cross_sections("fb2_hydro")), 0)
  expect_true(all(CROSS_SECTION_COLUMNS %in% names(read_cross_sections("fb2_hydro"))))
})

test_that("browsing writes one page per survey, extended points and all", {
  local_test_root()
  dir <- cross_section_dir()
  s <- xs_survey(station = "tr2_hydro", date = "2023-09-03", date_is = "on_or_before", method = "level")
  s$point_type[s$point == 1] <- "extended"
  s$height_m[s$point == 1] <- 3.5
  expect_true(write_cross_sections(s, file.path(dir, cross_section_filename("tr2_hydro", "level", "2023-09-03"))))
  expect_true(write_cross_sections(xs_survey(), file.path(dir, cross_section_filename("bta2_hydro", "laser", "2026-10-14"))))

  pdf <- tempfile(fileext = ".pdf")
  out <- capture.output(n <- browse_cross_sections(pdf = pdf))
  expect_equal(n, 2)
  expect_true(file.size(pdf) > 0)
  expect_match(paste(out, collapse = "\n"), "2 plot\\(s\\) written")

  out <- capture.output(n <- browse_cross_sections("fb2_hydro"))
  expect_equal(n, 0)
  expect_match(paste(out, collapse = "\n"), "No cross sections for fb2_hydro")
})

test_that("browsing one at a time steps forward and back, and e hides the extended points", {
  local_test_root()
  dir <- cross_section_dir()
  s <- xs_survey(station = "tr2_hydro", date = "2023-09-03", date_is = "on_or_before", method = "level")
  s$point_type[s$point == 1] <- "extended"
  expect_true(write_cross_sections(s, file.path(dir, cross_section_filename("tr2_hydro", "level", "2023-09-03"))))
  expect_true(write_cross_sections(xs_survey(), file.path(dir, cross_section_filename("bta2_hydro", "laser", "2026-10-14"))))

  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off(), add = TRUE)
  out <- with_inputs(c("", "b", "e", "", ""), capture.output(n <- browse_cross_sections()))
  expect_equal(n, 5)
  out <- paste(out, collapse = "\n")
  expect_match(out, "e hide extended points")
  expect_match(out, "e show extended points")
})

#### The migration ####

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/tidy_gut_surveys_v2.10.R"))

#' The gut survey folder as it was before the tidy, and two survey rows
#' citing its files
old_gut_folder <- function() {
  base <- file.path(wds("discrete"), "surveys", "gut_surveys")
  dir.create(base, recursive = TRUE, showWarnings = FALSE)
  writeLines("fall", file.path(base, "bta2_hydro_fall_rod_20261014.csv"))
  writeLines("reach", file.path(base, "bta2_hydro_reachlength_trupulse_2026-10-14.txt"))
  writeLines("fb2", file.path(base, "fb2_hydro_slope_survey_trupulse_2026-10-28.txt"))
  writeLines("rbc", file.path(base, "rb2_hydro_C_slope_survey_trupulse_2026-10-28.txt"))
  writeLines("xs", file.path(base, "rb2_hydro_cross_sections_trupulse_2026-10-28.txt"))
  writeLines("xs lower", file.path(base, "Bta2_lower_cross_section_2026-10-14.txt"))
  writeLines("x <- 1", file.path(base, GUT_SCRIPT))
  s <- read_table("surveys", remember = FALSE)
  s$notes[1] <- "fb2_hydro_slope_survey_trupulse_2026-10-28.txt; mean of two setups, which differ by 2.0 cm"
  s$notes[2] <- "rb2_hydro_C_slope_survey_trupulse_2026-10-28.txt; traverse out and back"
  write_table("surveys", s)
  base
}

test_that("files go to slope/ or cross_sections/ by name", {
  expect_equal(gut_survey_kind(c("Bta2_lower_cross_section_2026-10-14.txt",
                                 "rb2_hydro_cross_sections_trupulse_2026-10-28.txt",
                                 "bta2_hydro_fall_rod_20261014.csv", "fb2_hydro_slope_trupulse_20261028.txt")),
               c("cross_sections", "cross_sections", "slope", "slope"))
})

test_that("a note citing an old file is given the new name and its shots", {
  expect_equal(gut_survey_notes("fb2_hydro_slope_survey_trupulse_2026-10-28.txt; straight line"),
               "fb2_hydro_slope_trupulse_20261028.txt, shots 2-1 and 3-4; straight line")
  expect_equal(gut_survey_notes("rb2_hydro_C_slope_survey_trupulse_2026-10-28.txt; traverse"),
               "rb2_hydro_c_slope_trupulse_20261028.txt, legs 1-2, 3-4 out and 5-6, 7-8 back; traverse")
  expect_equal(gut_survey_notes(c("anything else", NA)), c("anything else", NA))
})

test_that("the dry run lists every change and makes none", {
  local_test_root()
  base <- old_gut_folder()
  before <- list.files(base, recursive = TRUE)
  notes <- read_table("surveys", remember = FALSE)$notes
  out <- paste(capture.output(tidy_gut_surveys()), collapse = "\n")
  expect_match(out, "6 file\\(s\\) to move or rename, 1 to delete, 2 note\\(s\\) to update")
  expect_match(out, "-> cross_sections/Bta2_lower_cross_section")
  expect_match(out, "-> slope/rb2_hydro_c_slope_trupulse_20261028.txt")
  expect_identical(list.files(base, recursive = TRUE), before)
  expect_identical(read_table("surveys", remember = FALSE)$notes, notes)
})

test_that("applied, it splits, renames, deletes the script and rewrites the notes - and again does nothing", {
  local_test_root()
  base <- old_gut_folder()
  out <- paste(capture.output(tidy_gut_surveys(dry_run = FALSE)), collapse = "\n")
  expect_match(out, "6 moved or renamed, 0 already there, 1 deleted, 2 note")
  expect_setequal(list.files(base), c("slope", "cross_sections"))
  expect_setequal(list.files(file.path(base, "slope")),
                  c("bta2_hydro_fall_rod_20261014.csv", "bta2_hydro_reach_trupulse_20261014.txt",
                    "fb2_hydro_slope_trupulse_20261028.txt", "rb2_hydro_c_slope_trupulse_20261028.txt"))
  expect_setequal(list.files(file.path(base, "cross_sections")),
                  c("rb2_hydro_cross_sections_trupulse_2026-10-28.txt", "Bta2_lower_cross_section_2026-10-14.txt"))
  expect_equal(readLines(file.path(base, "slope", "rb2_hydro_c_slope_trupulse_20261028.txt")), "rbc")
  n <- read_table("surveys", remember = FALSE)$notes
  expect_equal(n[1], "fb2_hydro_slope_trupulse_20261028.txt, shots 2-1 and 3-4; mean of two setups, which differ by 2.0 cm")
  expect_match(n[2], "^rb2_hydro_c_slope_trupulse_20261028.txt, legs")

  out <- paste(capture.output(tidy_gut_surveys(dry_run = FALSE)), collapse = "\n")
  expect_match(out, "already tidy")
  expect_match(out, "already done")
  expect_true(file.exists(file.path(get_gut_survey_dir(), "bta2_hydro_fall_rod_20261014.csv")))
})

test_that("a machine already split and renamed by hand halfway is finished in place", {
  local_test_root()
  base <- old_gut_folder()
  # The laptop's state: split, script moved into slope/, names not yet changed
  dir.create(file.path(base, "slope"))
  for (f in c("fb2_hydro_slope_survey_trupulse_2026-10-28.txt", GUT_SCRIPT)) {
    file.rename(file.path(base, f), file.path(base, "slope", f))
  }
  out <- paste(capture.output(tidy_gut_surveys(dry_run = FALSE)), collapse = "\n")
  expect_true(file.exists(file.path(base, "slope", "fb2_hydro_slope_trupulse_20261028.txt")))
  expect_false(file.exists(file.path(base, "slope", GUT_SCRIPT)))
  expect_false(file.exists(file.path(base, "slope", "fb2_hydro_slope_survey_trupulse_2026-10-28.txt")))
})

test_that("on the second machine, copies already arrived are confirmed and the old ones removed", {
  local_test_root()
  base <- old_gut_folder()
  dir.create(file.path(base, "slope"))
  file.copy(file.path(base, "fb2_hydro_slope_survey_trupulse_2026-10-28.txt"),
            file.path(base, "slope", "fb2_hydro_slope_trupulse_20261028.txt"))
  out <- paste(capture.output(tidy_gut_surveys(dry_run = FALSE)), collapse = "\n")
  expect_match(out, "5 moved or renamed, 1 already there")
  expect_false(file.exists(file.path(base, "fb2_hydro_slope_survey_trupulse_2026-10-28.txt")))
})

test_that("a different file of the same name in place stops it with nothing changed", {
  local_test_root()
  base <- old_gut_folder()
  dir.create(file.path(base, "slope"))
  writeLines("other", file.path(base, "slope", "bta2_hydro_fall_rod_20261014.csv"))
  before <- list.files(base, recursive = TRUE)
  notes <- read_table("surveys", remember = FALSE)$notes
  out <- paste(capture.output(r <- tidy_gut_surveys(dry_run = FALSE)), collapse = "\n")
  expect_false(r)
  expect_match(out, "different content")
  expect_identical(list.files(base, recursive = TRUE), before)
  expect_identical(read_table("surveys", remember = FALSE)$notes, notes)
})
