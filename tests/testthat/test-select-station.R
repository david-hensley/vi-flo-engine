# Station menus answered by typing the station, as well as by number.

stations <- c("dor1_vwc1 (\"Dor1 weather\")", "dor1_weather (\"Dor1 weather\")",
              "dor2_hydro (\"Dor-2025a\")", "sr1_hydro (\"sr1\")")

test_that("a station is chosen by its number, its id, or as much of the id as names one", {
  local_test_root()
  expect_equal(with_inputs("2", ui_select_from_menu("Select station:", stations))$value, stations[2])
  expect_equal(with_inputs("dor1_weather", ui_select_from_menu("Select station:", stations))$value, stations[2])
  expect_equal(with_inputs("DOR1_W", ui_select_from_menu("Select station:", stations))$value, stations[2])
  expect_equal(with_inputs("sr1", ui_select_from_menu("Select station:", stations))$value, stations[4])
})

test_that("an id that could be several, or none, is asked again", {
  local_test_root()
  r <- with_inputs(c("dor1", "nowhere", "dor2"), ui_select_from_menu("Select station:", stations))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "'dor1' could be dor1_vwc1, dor1_weather - type more of it")
  expect_match(out, "No station 'nowhere' here")
  expect_equal(r$value, stations[3])
  expect_match(out, "Enter number or station (or 'q' to quit)", fixed = TRUE)
})

test_that("a retired station behind the extra key is found by typing, without showing it", {
  local_test_root()
  r <- with_inputs("rb2", ui_select_from_menu("Select station:", stations[1:2],
                                              extra_key = "r", extra_label = "Show retired stations",
                                              extra_options = "rb2_hydro (\"Reef Bay\")"))
  expect_equal(r$value, "rb2_hydro (\"Reef Bay\")")
  # 'r' itself still shows the retired stations
  r <- with_inputs(c("r", "3"), ui_select_from_menu("Select station:", stations[1:2],
                                                    extra_key = "r", extra_label = "Show retired stations",
                                                    extra_options = "rb2_hydro (\"Reef Bay\")"))
  expect_equal(r$value, "rb2_hydro (\"Reef Bay\")")
})

test_that("a menu that is not of stations still wants a number", {
  local_test_root()
  r <- with_inputs(c("local", "3"), ui_select_from_menu("Select new status:", ACTIVE_STATUSES))
  expect_equal(r$value, "local")
  expect_match(paste(r$output, collapse = "\n"), "Please enter a number")
})
