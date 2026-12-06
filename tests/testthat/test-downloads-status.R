# Manual downloads at local stations, shared loggers, and status changes -
# in the field and from the desk.

pick_station <- function(station_id) {
  ids <- vapply(get_station_list(), `[[`, character(1), "station_id")
  as.character(match(station_id, ids))
}
set_status <- function(uids, status) {
  m <- read_table("device_metadata", remember = FALSE)
  m$status[m$unique_id %in% uids] <- status
  write_table("device_metadata", m, guard = FALSE)
}
cloud <- function(sn, at) data.frame(device_id = sn, name = sn,
                                     last_measurement = as.POSIXct(at, tz = "UTC"),
                                     stringsAsFactors = FALSE)
# The local weather station and its soil station share z6-90001
local_uvi <- function(env = parent.frame()) {
  local_test_root(env)
  withr::local_options(viflo.offline = TRUE, .local_envir = env)
  set_status(c("t-0005", "t-0006"), "local")
}
download_at_uvi <- function(how, shared, devices, extra = character(0)) {
  with_inputs(c("2026-11-20", pick_station("uvi_weather"), "1",
                how, "", "1", "Y",          # offload, default details, DAH, confirm
                shared, extra,              # log at uvi_vwc1 too?; cable's question
                "Y", "Y"),                  # the record matches, at both stations
              ui_log_download(devices = devices))
}

test_that("a phone offload already on ZentraCloud is logged at both stations, with nothing left waiting", {
  local_uvi()
  r <- download_at_uvi("1", "Y", cloud("z6-90001", "2026-11-20 18:30:00"))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "Press Enter for: Bluetooth to a phone")
  expect_match(out, "This logger also serves uvi_vwc1")
  expect_match(out, "the phone has uploaded them")

  log <- read_log()
  dl <- log[log$action_type == "download" & log$field_visit_date == "2026-11-20", ]
  expect_setequal(dl$station_id, c("uvi_weather", "uvi_vwc1"))
  expect_true(all(dl$details == "Bluetooth to a phone"))
  expect_equal(as.character(meta_row("t-0006")$last_visit), "2026-11-20")
  expect_equal(nrow(load_pending_ingest()), 0)
})

test_that("a phone offload not on ZentraCloud yet waits for the cloud, and clears itself when it arrives", {
  local_uvi()
  r <- download_at_uvi("1", "N", cloud("z6-90001", "2026-11-12 09:00:00"))
  expect_match(paste(r$output, collapse = "\n"), "no readings from the visit yet")
  p <- load_pending_ingest()
  expect_equal(p$stage, "awaiting_cloud_upload")
  expect_equal(p$station_id, "uvi_weather")
  # Logged at one station only, when the other is declined
  expect_false(any(read_log()$station_id == "uvi_vwc1" & read_log()$action_type == "download"))

  # Still not there: left alone
  expect_equal(nrow(clear_arrived_uploads(cloud("z6-90001", "2026-11-19 23:00:00"), verbose = FALSE)), 0)
  expect_equal(nrow(load_pending_ingest()), 1)
  # Arrived: cleared, and said
  out <- capture.output(cleared <- clear_arrived_uploads(cloud("z6-90001", "2026-11-21 08:00:00")))
  expect_equal(nrow(cleared), 1)
  expect_match(paste(out, collapse = "\n"), "has reached ZentraCloud - cleared")
  expect_equal(nrow(load_pending_ingest()), 0)
})

test_that("with ZentraCloud out of reach, a phone offload waits for the cloud", {
  local_uvi()
  r <- download_at_uvi("1", "N", NULL)
  expect_match(paste(r$output, collapse = "\n"), "could not be reached to check")
  expect_equal(load_pending_ingest()$stage, "awaiting_cloud_upload")
  # And nothing is cleared while it stays out of reach
  expect_equal(nrow(clear_arrived_uploads(verbose = FALSE)), 0)
})

test_that("a cable offload still asks whether it was uploaded", {
  local_uvi()
  r <- download_at_uvi("2", "N", cloud("z6-90001", "2026-11-20 18:30:00"), extra = "N")
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "Press Enter for: Cable to a computer")
  expect_match(out, "Have you uploaded this data to ZentraCloud?", fixed = TRUE)
  expect_equal(load_pending_ingest()$stage, "awaiting_cloud_upload")
})

test_that("an online station's download is not asked how it came off", {
  local_test_root()
  withr::local_options(viflo.offline = TRUE)
  r <- with_inputs(c("2026-11-20", pick_station("zzv_vwc1"), "1", "", "1", "Y", "Y"),
                   ui_log_download())
  expect_false(any(grepl("How did the data come off", r$output)))
})

test_that("a status changed on a visit gets its own entry, and is offered at the logger's other station", {
  local_test_root()
  answers <- c("2026-11-20", pick_station("uvi_weather"), "1",
               "1", "",                     # inspection, in good order
               "1",                         # DAH
               "N", "3",                    # status changed: local
               "Y",                         # uvi_vwc1 too
               "Y",                         # confirm
               "Y", "Y")                    # records match, at each station
  r <- with_inputs(answers, ui_log_maintenance())
  expect_match(paste(r$output, collapse = "\n"), "Also at: uvi_vwc1")
  expect_equal(meta_row("t-0005")$status, "local")
  expect_equal(meta_row("t-0006")$status, "local")
  log <- read_log()
  sc <- log[log$action_type == "status_change", ]
  expect_setequal(sc$station_id, c("uvi_weather", "uvi_vwc1"))
  expect_equal(sc$details[sc$station_id == "uvi_vwc1"], "Status online -> local. Changed with uvi_weather")
  expect_true(any(log$action_type == "inspection" & log$station_id == "uvi_weather"))
})

test_that("a status changed from the desk is logged at both stations and moves no visit date", {
  local_test_root()
  before <- c(meta_row("t-0005")$last_visit, meta_row("t-0006")$last_visit)
  answers <- c(pick_station("uvi_weather"),  # one logger there, so no device menu
               "N", "3",                     # status changed: local
               "Y",                          # uvi_vwc1 too
               "silent on ZentraCloud since 20 Nov",
               "1", "Y")                     # DAH, confirm
  r <- with_inputs(answers, ui_change_status_desk())
  expect_true(isTRUE(r$value))
  expect_equal(meta_row("t-0005")$status, "local")
  expect_equal(meta_row("t-0006")$status, "local")
  expect_equal(c(meta_row("t-0005")$last_visit, meta_row("t-0006")$last_visit), before)
  sc <- read_log()[read_log()$action_type == "status_change", ]
  expect_equal(nrow(sc), 2)
  expect_match(sc$details[sc$station_id == "uvi_weather"],
               "^Status online -> local. silent on ZentraCloud since 20 Nov. From the desk$")
  expect_match(sc$details[sc$station_id == "uvi_vwc1"], "Changed with uvi_weather. From the desk")
})

test_that("a local station heard from by itself is suggested back to online; a fresh offload is not", {
  local_uvi()
  recent <- Sys.time() - 3 * 3600
  todo <- get_network_todo(devices = cloud("z6-90001", format(recent, tz = "UTC")))
  # One line for the logger, under one of the stations it serves
  st <- todo[todo$type == "status", ]
  expect_equal(nrow(st), 1)
  expect_true(st$station %in% c("uvi_weather", "uvi_vwc1"))
  expect_match(st$issue[1], "marked local, but reached ZentraCloud 3 hours ago")
  expect_match(st$issue[1], "consider setting it back to online")

  # An offload logged today explains the recent reading
  create_maintenance_entry(field_visit_date = format(local_date(Sys.time())), station_id = "uvi_weather",
                           device_serial = "z6-90001", action_type = "download",
                           details = "Bluetooth to a phone", logged_by = "DAH")
  create_maintenance_entry(field_visit_date = format(local_date(Sys.time())), station_id = "uvi_vwc1",
                           device_serial = "z6-90001", action_type = "download",
                           details = "Bluetooth to a phone", logged_by = "DAH")
  todo <- get_network_todo(devices = cloud("z6-90001", format(recent, tz = "UTC")))
  expect_equal(sum(todo$type == "status"), 0)
})

test_that("unfinished offloads are on the to-do list, and one whose readings arrived is cleared instead", {
  local_uvi()
  add_pending_ingest("uvi_weather", "z6-90001", "2026-11-20", "DAH", "awaiting_cloud_upload")
  add_pending_ingest("zzb_hydro", "21652379", "2026-11-18", "DAH", "awaiting_temp_csv")
  todo <- get_network_todo(devices = cloud("z6-90001", "2026-11-12 09:00:00"))
  un <- todo[todo$type == "unfinished", ]
  expect_setequal(un$station, c("uvi_weather", "zzb_hydro"))
  expect_true(any(grepl("visited 20 Nov - not yet on ZentraCloud", un$issue)))

  todo <- get_network_todo(devices = cloud("z6-90001", "2026-11-21 09:00:00"))
  expect_equal(todo$station[todo$type == "unfinished"], "zzb_hydro")
  out <- capture.output(print_network_todo(todo))
  expect_true(any(grepl("UNFINISHED OFFLOADS", out)))
})

test_that("a station's record is reviewed at the desk: stamped, with no visit logged", {
  local_test_root()
  before <- read_log()
  r <- with_inputs(c(pick_station("zzv_vwc1"), "N", "Y"), ui_review_station())
  expect_true(isTRUE(r$value))
  expect_match(paste(r$output, collapse = "\n"), "zzv_vwc1 as recorded")
  stamp <- meta_row("t-0011")$last_reviewed_utc
  expect_lt(abs(as.numeric(difftime(Sys.time(), as.POSIXct(stamp, tz = "UTC"), units = "mins"))), 5)
  expect_equal(nrow(read_log()), nrow(before))
  todo <- get_network_todo(devices = cloud("z6-38175", format(Sys.time(), tz = "UTC")),
                           details = parse_device_details(list()))
  expect_false(any(todo$station == "zzv_vwc1" & todo$type == "metadata review"))
})

test_that("a port's note is added in the review, and shown with the port", {
  local_test_root()
  r <- with_inputs(c(pick_station("zzu_vwc1"), "Y", "1", "cable cut, left in the logger", "Y", "Y"),
                   ui_review_station())
  p <- read_table("zentra_ports")
  expect_equal(p$note[p$unique_id == "t-0010" & p$port == 2 & is.na(p$valid_to)], "cable cut, left in the logger")
  r <- with_inputs(c(pick_station("zzu_vwc1"), "N", "Y", "Y"), ui_review_station())
  expect_match(paste(r$output, collapse = "\n"), "note: cable cut, left in the logger")
})


test_that("a ZL6 marked manual is sent to ZentraCloud, never asked for a file", {
  local_test_root()
  r <- with_inputs(character(0), ui_ingest_local_data(
    station_id = "zzu_vwc1", device_serial = "z6-13368", station_type = "vwc",
    mfger = "METER", field_visit_date = Sys.Date(), logged_by = "DAH"))
  expect_null(r$value)
  expect_match(paste(r$output, collapse = "\n"), "reaches VI-FLO through ZentraCloud")
})
