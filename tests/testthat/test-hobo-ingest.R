# The HOBO ingest: the export saved under the logger's own name, found if a
# space or a capital went astray, offered if saved under another name - and a
# pond logger sent all the way through, which nothing had done before its first
# real download.

write_pond_export <- function(path, serial = "90000003") {
  times <- format(seq(as.POSIXct("2026-11-01 00:00:00", tz = "Etc/GMT+4"), by = 900, length.out = 8),
                  "%m/%d/%y %I:%M:%S %p")
  writeLines(c('"Plot Title: Test Pond level"',
               paste0('"#","Date Time, GMT-04:00","Abs Pres, kPa (LGR S/N: ', serial,
                      ', SEN S/N: ', serial, ')","Temp, °C (LGR S/N: ', serial, ', SEN S/N: ', serial, ')"'),
               paste0(1:8, ",", times, ",", sprintf("%.3f", 104.1 + (1:8) / 100), ",", 27.5)),
             path, useBytes = TRUE)
  path
}
ingest_pond <- function(answers) {
  with_inputs(answers, ui_ingest_local_data("srl1_pond", "90000003", "pond", "HOBO",
                                            "2026-11-20", "DAH"))
}
archived <- function() list.files(wds("device_hobo"), pattern = "^90000003_.*_raw\\.rds$")

test_that("the export is asked for under the logger's own name, and found there", {
  local_test_root()
  write_pond_export(file.path(wds("device_hobo"), "Test Pond level.csv"))
  r <- ingest_pond(c("Y", "Y", "", "Y"))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "save it as:\n\n     Test Pond level.csv", fixed = TRUE)
  expect_match(out, "HOBOware offers this name already")
  expect_true(isTRUE(r$value))
  expect_length(archived(), 1)
  expect_false(file.exists(file.path(wds("device_hobo"), "Test Pond level.csv")))
  dl <- load_download_log()
  expect_true(any(dl$device_serial == "90000003" & basename(dl$filepath) == archived()))
})

test_that("a stray space or capital in the saved name does not matter", {
  local_test_root()
  write_pond_export(file.path(wds("device_hobo"), "test pond level .csv"))
  r <- ingest_pond(c("Y", "Y", "", "Y"))
  expect_true(isTRUE(r$value))
  expect_length(archived(), 1)
})

test_that("an export saved under another name since the instructions is offered, and used on a yes", {
  local_test_root()
  f <- write_pond_export(file.path(wds("device_hobo"), "export (2).csv"))
  Sys.setFileTime(f, Sys.time() + 3600)       # saved after the instructions appeared
  r <- ingest_pond(c("Y", "Y", "", "Y", "Y"))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "Test Pond level.csv is not in the folder, but this was saved there since")
  expect_match(out, "export (2).csv", fixed = TRUE)
  expect_true(isTRUE(r$value))
  expect_length(archived(), 1)
})

test_that("declined, the offered file is left alone and the task can wait", {
  local_test_root()
  f <- write_pond_export(file.path(wds("device_hobo"), "export (2).csv"))
  Sys.setFileTime(f, Sys.time() + 3600)
  r <- ingest_pond(c("Y", "Y", "", "N", "2"))
  expect_false(isTRUE(r$value))
  expect_true(file.exists(f))
  expect_equal(load_pending_ingest()$stage, "awaiting_temp_csv")
  expect_length(archived(), 0)
})

test_that("a file under the right name but from another logger is refused by its serial", {
  local_test_root()
  write_pond_export(file.path(wds("device_hobo"), "Test Pond level.csv"), serial = "21652379")
  r <- ingest_pond(c("Y", "Y", "", "2"))
  expect_false(isTRUE(r$value))
  expect_length(archived(), 0)
  expect_equal(load_pending_ingest()$stage, "awaiting_temp_csv")
})

test_that("an export begun before the change, under the old name, is still found", {
  local_test_root()
  write_pond_export(file.path(wds("device_hobo"), "90000003_raw_temp.csv"))
  r <- ingest_pond(c("Y", "Y", "", "Y"))
  expect_true(isTRUE(r$value))
})

test_that("a pond logger goes through to Product 2 as a gauge's does", {
  local_test_root()
  write_pond_export(file.path(wds("device_hobo"), "Test Pond level.csv"))
  ingest_pond(c("Y", "Y", "", "Y"))
  build_p2("srl1_pond", 2026, quiet = TRUE)
  wl <- read_product("srl1_pond", "abs_pressure")
  expect_equal(nrow(wl[!is.na(wl$value), ]), 8)
  expect_equal(unique(wl$device_serial[!is.na(wl$value)]), "90000003")
  expect_equal(nrow(read_product("srl1_pond", "water_temp")[!is.na(read_product("srl1_pond", "water_temp")$value), ]), 8)
})

test_that("a pond logger's memory is counted like a gauge's", {
  local_test_root()
  todo <- get_network_todo(devices = data.frame(device_id = character(0), name = character(0),
                                                last_measurement = as.POSIXct(character(0))))
  mem <- todo[todo$type == "memory" & todo$station == "srl1_pond", ]
  # 21,600 readings at 15 minutes from 13 May 2026, 18:00
  days <- as.numeric(difftime(as.POSIXct("2026-05-13 18:00:00", tz = PROJECT_TZ) + 21600 * 900,
                              Sys.time(), units = "days"))
  if (days <= 60) {
    expect_equal(nrow(mem), 1)
    expect_match(mem$issue, "24 Dec 2026")
  }
})
