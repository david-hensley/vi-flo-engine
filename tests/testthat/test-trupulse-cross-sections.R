# Cross sections from TruPulse exports: reading the shots, finding the
# sections and their banks, and the metadata manager workflow that files them.
# The fixtures are October 2026's exports for bta2 and rb2, without their GPS
# positions.

tp_fixture <- function(name) fixture_path("trupulse", name)
BTA2_FILES <- c("Bta2_upstream_cross_section_2026-10-14.txt", "Bta2_middle_cross_section_2026-10-14.txt",
                "Bta2_lower_cross_section_2026-10-14.txt")
RB2_FILE <- "rb2_hydro_cross_sections_trupulse_2026-10-28.txt"

test_that("an export's shots are read, and a shot that missed is left out", {
  s <- read_trupulse_shots(tp_fixture("Bta2_middle_cross_section_2026-10-14.txt"))
  expect_equal(nrow(s), 13)                     # 14 measurements, #7 has no distance
  expect_false(7 %in% s$shot)
  expect_equal(s$hd[1], 3.77); expect_equal(s$vd[1], 0.47); expect_equal(s$az[1], 80.4)
  rb <- read_trupulse_shots(tp_fixture(RB2_FILE))
  expect_equal(nrow(rb), 53)
  expect_equal(trimws(rb$note[1]), "Toward right bank")
  expect_match(read_trupulse_shots(tempfile()), "not found")
  f <- tempfile(); writeLines("nothing here", f)
  expect_match(read_trupulse_shots(f), "does not look like a TruPulse export")
})

test_that("compass directions and degrees are both understood", {
  expect_equal(compass_bearing("S"), 180)
  expect_equal(compass_bearing("ne"), 45)
  expect_equal(compass_bearing("SSW"), 202.5)
  expect_equal(compass_bearing("170"), 170)
  expect_true(is.na(compass_bearing("down")))
  expect_true(is.na(compass_bearing("400")))
})

test_that("rb2's one export holds three sections, found where the notes say they begin", {
  rb <- read_trupulse_shots(tp_fixture(RB2_FILE))
  sp <- trupulse_sections(rb$az)
  expect_equal(as.vector(table(sp$section)), c(17, 17, 19))
  starts <- rb$shot[!duplicated(sp$section)]
  expect_true(all(grepl("cross section", rb$note[rb$shot %in% starts[-1]], ignore.case = TRUE)))
})

test_that("each of bta2's exports is one section", {
  for (f in BTA2_FILES) {
    expect_equal(max(trupulse_sections(read_trupulse_shots(tp_fixture(f))$az)$section), 1, info = f)
  }
})

test_that("the flow direction puts the banks the right way round", {
  rb <- read_trupulse_shots(tp_fixture(RB2_FILE))
  r <- trupulse_cross_sections(list(rb), "rb2_hydro", "2026-10-28", compass_bearing("S"), "rb.txt")
  expect_length(cross_section_problems(r$rows), 0)
  # rb2 flows south, so the left bank is east; the first shots point west,
  # "Toward right bank", and are on the positive side
  first <- r$rows[r$rows$notes == "shot 1", ]
  expect_true(first$offset_m > 0)
  expect_equal(first$offset_m, 15.42)
  expect_false(any(r$sections$doubtful))
  # The field notes, each with its shot, gathered by section
  expect_match(r$sections$notes[1], "^shot 1: Toward right bank")
  expect_match(r$sections$notes[2], "^shot 18: Second Cross Section")
  # Each section from its own thalweg; the height is the vertical distance
  s1 <- r$rows[r$rows$section == "1", ]
  expect_equal(min(s1$height_m), 0)
  expect_equal(s1$height_m[s1$notes == "shot 1"], 0.05 - (-1.35))
  # Wrong by less than 90 degrees changes nothing
  r2 <- trupulse_cross_sections(list(rb), "rb2_hydro", "2026-10-28", compass_bearing("SE"), "rb.txt")
  expect_equal(r2$rows$offset_m, r$rows$offset_m)
})

test_that("bta2, flowing south: upstream and middle begin on the left bank, lower on the right", {
  shots <- lapply(tp_fixture(BTA2_FILES), read_trupulse_shots)
  b <- trupulse_cross_sections(shots, "bta2_hydro", "2026-10-14", compass_bearing("S"),
                               c("u.txt", "m.txt", "l.txt"), c("upstream", "middle", "lower"))
  expect_equal(b$sections$section, c("upstream", "middle", "lower"))
  first <- function(sec) b$rows$offset_m[b$rows$section == sec & b$rows$notes == "shot 1"]
  expect_true(first("upstream") < 0)
  expect_true(first("middle") < 0)
  expect_true(first("lower") > 0)
  expect_equal(unique(b$rows$source[b$rows$section == "lower"]), "l.txt")
})

test_that("a direction along the section rather than across it is called doubtful", {
  shots <- lapply(tp_fixture(BTA2_FILES), read_trupulse_shots)
  b <- trupulse_cross_sections(shots, "bta2_hydro", "2026-10-14", compass_bearing("E"), c("u", "m", "l"))
  expect_true(b$sections$doubtful[1])
  expect_true(b$sections$doubtful[2])
})

test_that("flipping a section mirrors it and renumbers its points across", {
  rb <- read_trupulse_shots(tp_fixture(RB2_FILE))
  r <- trupulse_cross_sections(list(rb), "rb2_hydro", "2026-10-28", 180, "rb.txt")$rows
  f <- flip_cross_section(r, "2")
  expect_equal(f$offset_m[f$section == "2"], sort(-r$offset_m[r$section == "2"]))
  expect_equal(f[f$section != "2", ], r[r$section != "2", ], ignore_attr = TRUE)
  expect_equal(unique(f$section), c("1", "2", "3"))
  expect_length(cross_section_problems(f), 0)
})

#### The workflow ####

test_that("bta2's three exports become one survey, named, filed and logged", {
  local_test_root()
  dir <- cross_section_dir()
  file.copy(tp_fixture(BTA2_FILES), dir)
  grDevices::pdf(NULL); on.exit(grDevices::dev.off(), add = TRUE)
  answers <- c("2026-10-14", "1",          # date, DAH
               "bta2_hydro",               # station
               "3,2,1",                    # exports: upstream, middle, lower as listed
               "S",                        # flowing south
               "upstream", "middle", "lower",
               "y")
  run <- with_inputs(answers, ui_survey_cross_sections()); out <- run$output
  expect_true(isTRUE(run$value))
  expect_setequal(list.files(dir),
                  c("bta2_hydro_cross_sections_trupulse_20261014.csv",
                    "bta2_hydro_cross_sections_trupulse_20261014_upstream.txt",
                    "bta2_hydro_cross_sections_trupulse_20261014_middle.txt",
                    "bta2_hydro_cross_sections_trupulse_20261014_lower.txt"))
  x <- read_cross_sections("bta2_hydro")
  expect_equal(unique(x$section), c("lower", "middle", "upstream"))
  expect_equal(unique(x$source[x$section == "upstream"]), "bta2_hydro_cross_sections_trupulse_20261014_upstream.txt")
  expect_equal(unique(x$method), "laser")
  log <- read_table("maintenance_log", remember = FALSE)
  entry <- log[log$action_type == "survey" & log$station_id == "bta2_hydro", ]
  expect_equal(nrow(entry), 1)
  expect_equal(entry$unique_id, "t-0001")
  expect_match(entry$details, "3 cross section")
})

test_that("a flipped section is saved flipped, and an existing survey entry is not doubled", {
  local_test_root()
  dir <- cross_section_dir()
  file.copy(tp_fixture("Bta2_lower_cross_section_2026-10-14.txt"), dir)
  create_maintenance_entry(field_visit_date = as.Date("2026-10-14"), station_id = "bta2_hydro",
                           unique_id = "t-0001", action_type = "survey", details = "slope", logged_by = "DAH")
  grDevices::pdf(NULL); on.exit(grDevices::dev.off(), add = TRUE)
  answers <- c("2026-10-14", "1", "bta2_hydro", "1", "S", "lower", "f lower", "y")
  run <- with_inputs(answers, ui_survey_cross_sections()); out <- run$output
  expect_true(isTRUE(run$value))
  expect_match(paste(out, collapse = "\n"), "already has a survey")
  x <- read_cross_sections("bta2_hydro")
  expect_true(x$offset_m[x$notes == "shot 1"] < 0)      # flipped from the right bank
  expect_equal(list.files(dir), c("bta2_hydro_cross_sections_trupulse_20261014.csv",
                                  "bta2_hydro_cross_sections_trupulse_20261014.txt"))
  log <- read_table("maintenance_log", remember = FALSE)
  expect_equal(sum(log$action_type == "survey" & log$station_id == "bta2_hydro"), 1)
})

test_that("with nothing waiting, it says where exports go; canceling leaves the exports alone", {
  local_test_root()
  run <- with_inputs(c("2026-10-14", "1", "bta2_hydro"), ui_survey_cross_sections()); out <- run$output
  expect_null(run$value)
  expect_match(paste(out, collapse = "\n"), "No exports waiting")

  dir <- cross_section_dir()
  file.copy(tp_fixture("Bta2_lower_cross_section_2026-10-14.txt"), dir)
  grDevices::pdf(NULL); on.exit(grDevices::dev.off(), add = TRUE)
  run <- with_inputs(c("2026-10-14", "1", "bta2_hydro", "1", "S", "", "q"), ui_survey_cross_sections())
  expect_null(run$value)
  expect_equal(list.files(dir), "Bta2_lower_cross_section_2026-10-14.txt")
})
