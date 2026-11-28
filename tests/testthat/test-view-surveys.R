# The surveys in the metadata manager's view menu.

out_of <- function(r) paste(r$output, collapse = "\n")

test_that("by station: every survey there, newest first, and what the sensor heights come to", {
  local_test_root()
  add_survey_rows(survey_row("bta2_hydro", "t-0001", "2026-11-25", "height_cm", "rebar", 40,
                             relative_to = "bed", method = "tape"))
  r <- with_inputs(c("1", "1"), ui_view_surveys())
  out <- out_of(r)
  expect_match(out, "Surveys - Station: bta2_hydro")
  expect_match(out, "Found 5 surveys")
  expect_match(out, "testb: reach 24.16 m to testa - laser, 2026-10-14")
  expect_match(out, "bta2_hydro_fall_rod_20261014.csv, setups 2 and 3", fixed = TRUE)
  # Newest first: the November row before the October ones
  expect_lt(regexpr("rebar 40 cm above bed", out), regexpr("rebar 24.94 cm above sensor", out))
  # Chained through the rebar: 40 - 24.94
  expect_match(out, "testa: 15.06 cm above the bed")
  expect_match(out, "testb: not surveyed against the bed")
})

test_that("a sensor dug in below the bed shows as below it", {
  local_test_root()
  add_survey_rows(survey_row("zzb_hydro", "t-0007", "2026-11-25", "height_cm", "bed", 6,
                             relative_to = "sensor", method = "tape"))
  stations <- sort(unique(load_surveys()$station_id))
  r <- with_inputs(c("1", as.character(match("zzb_hydro", stations))), ui_view_surveys())
  expect_match(out_of(r), "real U20: 6 cm below the bed")
})

test_that("by kind: only falls between loggers", {
  local_test_root()
  r <- with_inputs(c("2", "2"), ui_view_surveys())
  out <- out_of(r)
  expect_match(out, "Heights between loggers - falls")
  expect_match(out, "Found 1 survey\n")
  expect_match(out, "rebar 12.94 cm above testa's rebar")
  expect_false(grepl("reach 24.16", out))
})

test_that("GNSS ground elevations come from their maintenance log entries", {
  local_test_root()
  create_maintenance_entry(field_visit_date = "2026-11-20", station_id = "srl1_pond",
                           unique_id = "t-0004", action_type = "survey",
                           details = "GNSS survey: elev 10.000 -> 10.512 m VIVD09 (test)",
                           logged_by = "DAH")
  r <- with_inputs(c("2", "4"), ui_view_surveys())
  out <- out_of(r)
  expect_match(out, "Found 1 survey\n")
  expect_match(out, "Test Pond level: ground elevation by GNSS, elev 10.000 -> 10.512 m VIVD09")
})

test_that("all surveys are grouped by station; q goes back", {
  local_test_root()
  out <- out_of(with_inputs("5", ui_view_surveys()))
  expect_match(out, "Found 6 surveys")
  expect_match(out, "\nbta2_hydro\n")
  expect_match(out, "\nuvi_weather\n")
  expect_null(with_inputs("q", ui_view_surveys())$value)
})

test_that("the view menu offers the surveys, with the network views after them", {
  local_test_root()
  r <- with_inputs(c("3", "5", "5", "N"), metadata_manager())
  out <- out_of(r)
  expect_match(out, "  5. Surveys\n\n  6. Network status", fixed = TRUE)
  expect_match(out, "  7. What needs attention", fixed = TRUE)
  expect_match(out, "View Surveys")
  expect_match(out, "Found 6 surveys")
})
