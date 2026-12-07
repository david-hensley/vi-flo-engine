################################################################################
# Stations named the short way - match_stations() and the functions using it
################################################################################

meta <- data.frame(
  station_id   = c("sr1_hydro", "sr1_weather", "sr2_hydro", "srl1_pond", "fb2_vwc1", "bt1_pond", "cb1_weather"),
  site         = c("sr1", "sr1", "sr2", "srl1", "fb2", "bt1", "cb1"),
  station_type = c("hydro", "weather", "hydro", "pond", "vwc", "pond", "weather"),
  lat          = c(17.77, 17.77, 17.76, 17.78, 18.33, 18.34, 18.32),
  lon          = c(-64.76, -64.76, -64.75, -64.76, -64.95, -64.70, -64.79),
  stringsAsFactors = FALSE)

test_that("a site, a site's letters, a type and an island each name their stations", {
  expect_equal(match_stations("SR1", meta), c("sr1_hydro", "sr1_weather"))
  expect_equal(match_stations("sr", meta), c("sr1_hydro", "sr1_weather", "sr2_hydro"))
  expect_equal(match_stations("pond", meta), c("bt1_pond", "srl1_pond"))
  expect_equal(match_stations("stx", meta), c("sr1_hydro", "sr1_weather", "sr2_hydro", "srl1_pond"))
  expect_equal(match_stations("stt", meta), c("fb2_vwc1"))
  expect_equal(match_stations("stj", meta), c("bt1_pond", "cb1_weather"))
  expect_equal(match_stations("sr1_hydro", meta), "sr1_hydro")
})

test_that("the same kind adds up; different kinds narrow", {
  expect_equal(match_stations(c("sr1", "fb2"), meta), c("fb2_vwc1", "sr1_hydro", "sr1_weather"))
  expect_equal(match_stations(c("sr", "hydro"), meta), c("sr1_hydro", "sr2_hydro"))
  expect_equal(match_stations(c("stj", "weather"), meta), "cb1_weather")
  expect_equal(match_stations(c("pond", "weather", "stj"), meta), c("bt1_pond", "cb1_weather"))
})

test_that("a site's letters match whole, so sr is not srl1", {
  expect_false("srl1_pond" %in% match_stations("sr", meta))
  expect_equal(match_stations("srl", meta), "srl1_pond")
})

test_that("a term naming nothing says what there is; terms naming nothing together say so", {
  expect_error(match_stations("xyz", meta), "Sites: .*SR1")
  expect_error(match_stations(c("fb2", "pond"), meta), "none together")
  expect_null(match_stations(NULL, meta))
})

test_that("one station, or a clear stop naming them", {
  expect_equal(match_station(c("sr1", "hydro"), meta), "sr1_hydro")
  expect_error(match_station("sr1", meta), "names 2 stations")
})

test_that("a full station ID the metadata does not hold is still taken as itself", {
  expect_equal(match_stations("zz9_hydro", meta), "zz9_hydro")
})

test_that("the islands are split at 18 N and 64.813982 W", {
  expect_equal(island_of(c(17.99, 18.01, 18.01), c(-64.9, -64.9, -64.8)), c("stx", "stt", "stj"))
})

test_that("the to-do list and the roster take the short names", {
  local_test_root()
  todo <- data.frame(station = c("bta2_hydro", "(all)", "zz1_weather"), device = NA, severity = "low",
                     issue = c("issue-alpha", "issue-beta", "issue-gamma"), type = "status", stringsAsFactors = FALSE)
  out <- paste(capture.output(print_network_todo("bta2", status = todo)), collapse = "\n")
  expect_match(out, "issue-alpha")
  expect_false(grepl("issue-beta|issue-gamma", out))
  # Given first, a list is still taken as the list
  out <- paste(capture.output(print_network_todo(todo)), collapse = "\n")
  expect_match(out, "issue-gamma")
})
