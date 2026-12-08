# The to-do list: what it leaves out because it is already known, and what it
# says about Product 2 now the weekly job runs from a release.

U20 <- "21652379_20260828_20260902_raw.rds"
VWC <- "z6-38175_20261001_20261001_20261001T171457_raw.rds"

set_status <- function(uid, status) {
  m <- read_table("device_metadata", remember = FALSE)
  m$status[m$unique_id == uid] <- status
  write_table("device_metadata", m, guard = FALSE)
}
quiet_devices <- function(...) {
  sn <- c(...)
  data.frame(device_id = sn, name = sn,
             last_measurement = rep(Sys.time() - 10 * 86400, length(sn)),
             stringsAsFactors = FALSE)
}
run_at <- function(t) data.frame(started_utc = t, job = "zentra_download", status = "ok")

test_that("a defunct or local logger's silence is not news; an online one's is", {
  local_test_root()
  set_status("t-0011", "defunct")
  set_status("t-0005", "local"); set_status("t-0006", "local")
  todo <- get_network_todo(devices = quiet_devices("z6-13368", "z6-38175", "z6-90001"))
  silent <- todo$station[todo$type == "reporting"]
  expect_true(all(c("zzu_weather") %in% silent))
  expect_false(any(c("zzv_vwc1", "uvi_weather", "uvi_vwc1") %in% silent))
  # The defunct one is still there, once, under known broken
  expect_equal(sum(todo$station == "zzv_vwc1"), 1)
  expect_equal(as.character(todo$type[todo$station == "zzv_vwc1"]), "known broken")
})

test_that("a release tagged since the last run is the one Product 2 line that needs no fault", {
  local_test_root()
  now <- Sys.time()
  none <- data.frame(station_id = character(0), year = integer(0), reason = character(0))
  rel <- list(tag = "v2.10.0", when = now - 3600)

  a <- p2_attention(stale = none, run = run_at(now - 86400), release = rel)
  expect_equal(nrow(a), 1)
  expect_match(a$issue, "v2.10.0 tagged since the last weekly run")

  expect_equal(nrow(p2_attention(stale = none, run = run_at(now), release = rel)), 0)
  # No successful run at all: the release is still waiting
  expect_equal(nrow(p2_attention(stale = none, run = NULL, release = rel)), 1)
})

test_that("stale only because the code changed is never listed", {
  local_test_root()
  s <- data.frame(station_id = "zzb_hydro", year = 2026L, reason = "the Product 2 code changed")
  expect_equal(nrow(p2_attention(stale = s, run = run_at(Sys.time()), release = NULL)), 0)
})

test_that("metadata changed before the last run and still stale is listed; changed since, it is the next run's work", {
  local_test_root()
  s <- data.frame(station_id = "zzb_hydro", year = 2026L, reason = "its loggers' metadata changed")
  started <- Sys.time()
  old <- started - 7 * 86400
  Sys.setFileTime(c(table_path("device_metadata"), table_path("zentra_ports")), old)
  a <- p2_attention(stale = s, run = run_at(started), release = NULL)
  expect_equal(nrow(a), 1)
  expect_match(a$issue, "still stale after the weekly run of")
  expect_match(a$issue, "its loggers' metadata changed")

  Sys.setFileTime(table_path("device_metadata"), started + 60)
  expect_equal(nrow(p2_attention(stale = s, run = run_at(started), release = NULL)), 0)
})

test_that("a Product 1 file logged before the last run and never built is listed; one logged since is not", {
  local_test_root(); place_p1(U20)
  build_p2("zzb_hydro", 2026, quiet = TRUE)
  extra <- "21652379_20260902_20260910_raw.rds"
  file.copy(file.path(wds("device_hobo"), U20), file.path(wds("device_hobo"), extra))
  lp <- table_path("download_log")
  dl <- read.csv(lp, stringsAsFactors = FALSE)
  row <- dl[dl$device_serial == "21652379", ][1, ]
  row$filepath <- sub(U20, extra, row$filepath)
  row$timestamp_utc <- "2026-11-01 12:00:00"
  write.csv(rbind(dl, row), lp, row.names = FALSE)

  stale <- p2_stale()
  expect_equal(stale$reason[stale$station_id == "zzb_hydro"], "1 new Product 1 file(s)")
  a <- p2_attention(stale = stale, run = run_at(as.POSIXct("2026-11-23 11:00:00", tz = "UTC")),
                    release = NULL)
  expect_equal(a$station, "zzb_hydro")
  expect_match(a$issue, "1 new Product 1 file")

  b <- p2_attention(stale = stale, run = run_at(as.POSIXct("2026-10-26 11:00:00", tz = "UTC")),
                    release = NULL)
  expect_equal(nrow(b), 0)
})

test_that("the newest release this engine folder knows is found with its date", {
  base <- withr::local_tempdir()
  g <- function(...) system2("git", c("-C", shQuote(base), "-c", "user.name=t", "-c", "user.email=t@t", ...),
                             stdout = FALSE, stderr = FALSE)
  system2("git", c("init", "--quiet", shQuote(base)))
  writeLines("x", file.path(base, "a")); g("add", "-A"); g("commit", "--quiet", "-m", "a")
  g("tag", "v2.9.0"); g("tag", "-a", "v2.10.0", "-m", "release"); g("tag", "notes")
  r <- local_newest_release(base)
  expect_equal(r$tag, "v2.10.0")
  expect_true(inherits(r$when, "POSIXct"))
  expect_lt(abs(as.numeric(difftime(r$when, Sys.time(), units = "mins"))), 5)
  expect_null(local_newest_release(withr::local_tempdir()))

  # The same date whatever the machine's time zone - git writes UTC as "Z",
  # which once left GitHub's test machine with no date at all
  for (tz in c("UTC", "America/St_Thomas", "Asia/Kolkata")) {
    withr::with_envvar(c(TZ = tz), {
      w <- local_newest_release(base)$when
      expect_false(is.na(w), info = tz)
      expect_equal(as.numeric(w), as.numeric(r$when), info = tz)
    })
  }
})

test_that("subscriptions and settings: inactive at once, lapsing a month ahead, intervals and waiting changes", {
  local_test_root()
  epoch <- function(days) as.numeric(as.POSIXct(Sys.Date() + days)) + 43200
  details <- parse_device_details(list(
    list(device_id = "z6-90001",                         # lapses in 20 days, will not renew
         subscription = list(status = "active", expiration_date = epoch(20), auto_renew = FALSE),
         settings = list(logging_interval = 5), pending = NULL,
         connectivity = list(pending_host_server = NULL, config_blockers = list())),
    list(device_id = "z6-13368",                         # inactive, a change blocked by it
         subscription = list(status = "inactive", expiration_date = epoch(-3), auto_renew = FALSE),
         settings = list(logging_interval = 15), pending = list(logging_interval = 5),
         connectivity = list(pending_host_server = NULL, config_blockers = list("no_subscription"))),
    list(device_id = "z6-38175",                         # renews by itself: nothing
         subscription = list(status = "active", expiration_date = epoch(10), auto_renew = TRUE),
         settings = list(logging_interval = 15), pending = NULL,
         connectivity = list(pending_host_server = "in.zentracloud.io", config_blockers = list()))))
  todo <- get_network_todo(devices = quiet_devices(), details = details)
  subs <- todo[todo$type == "subscription", ]
  expect_equal(subs$severity[subs$station == "zzu_weather"], factor("high", levels(subs$severity)))
  expect_match(subs$issue[subs$station == "uvi_weather"], "paid through .*does not renew")
  expect_equal(nrow(subs), 2)
  st <- todo$issue[todo$type == "status"]
  expect_true(any(grepl("logs every 5 minutes on ZentraCloud; interval_min says 15", st)))
  expect_true(any(grepl("logging interval 15 to 5 minutes - blocked: no subscription", st)))
  expect_true(any(grepl("a move to in.zentracloud.io", st)))
})

test_that("ZentraCloud out of reach is said under subscriptions, not read as all well", {
  local_test_root()
  todo <- get_network_todo(devices = quiet_devices())
  expect_match(todo$issue[todo$type == "subscription"], "subscriptions and settings were NOT checked")
})

test_that("a defunct logger is under known broken only; a local one keeps its subscription, not its waiting changes", {
  local_test_root()
  set_status("t-0011", "defunct")                                  # zzv_vwc1
  set_status("t-0009", "local"); set_status("t-0010", "local")     # zzu
  lapsed <- function(sn) list(device_id = sn, subscription = list(status = "inactive"),
                              settings = list(logging_interval = 15), pending = list(name = "x"),
                              connectivity = list(config_blockers = list("no_subscription")))
  todo <- get_network_todo(devices = quiet_devices(),
                           details = parse_device_details(list(lapsed("z6-38175"), lapsed("z6-13368"))))
  expect_equal(as.character(todo$type[todo$station == "zzv_vwc1"]), "known broken")
  zzu <- todo[todo$station == "zzu_weather", ]
  expect_true("subscription" %in% zzu$type)
  expect_false(any(grepl("waiting", zzu$issue)))
})


test_that("a weather station more than 3 degrees off level is listed; a G2's combined angle counts", {
  local_test_root()
  long <- read_p1_long(fixture_path("p1", "z6-13368_20260928_20260928_20260928T134705_raw.rds"))
  expect_true(all(abs(tilt_from_readings(long)) < 3))
  expect_null(tilt_from_readings(long[!grepl("axis|Tilt", long$measurement), ]))
  g2 <- long[long$measurement == "Y-axis Level", ]
  g2$measurement <- "Tilt Angle"; g2$value <- 6.3
  expect_equal(tilt_from_readings(g2), c(Tilt = 6.3))

  env <- environment(get_network_todo); real <- get("newest_p1_readings", envir = env)
  assign("newest_p1_readings", function(sn) if (sn == "z6-13368") g2 else NULL, envir = env)
  withr::defer(assign("newest_p1_readings", real, envir = env))
  todo <- get_network_todo(devices = quiet_devices(), details = parse_device_details(list()))
  expect_match(todo$issue[todo$station == "zzu_weather" & todo$type == "faults"], "off level - Tilt 6.3")
})

test_that("a sensor whose latest reading carries an error code is listed, once per port and fault", {
  long <- data.frame(port = c(1, 1, 1, 2), sensor = c("ATMOS 41", "ATMOS 41", "ATMOS 41", "TEROS 12"),
                     measurement = c("Atmospheric Pressure", "Atmospheric Pressure", "VPD", "Water Content"),
                     datetime = as.POSIXct("2026-12-01", tz = "UTC") + c(0, 900, 900, 900),
                     value = NA, error_code = c(0, 136, 136, 0))
  f <- sensor_faults(long, c("136" = "Sensor reading out of range"))
  expect_equal(nrow(f), 1)
  expect_equal(f$issue, "port 1 (ATMOS 41) - Atmospheric Pressure, VPD: Sensor reading out of range (code 136)")
  long$error_code[2:3] <- 0                                  # cleared since: not listed
  expect_equal(nrow(sensor_faults(long)), 0)
})

test_that("a fault is listed under its port's station; a port that belongs to none is not listed", {
  local_test_root()
  long <- read_p1_long(fixture_path("p1", "z6-13368_20260928_20260928_20260928T134705_raw.rds"))
  last <- long[long$datetime == max(long$datetime) & long$measurement == "Air Temperature", ]
  stray <- last; stray$port <- 9L                            # nothing recorded on port 9
  last$error_code <- 136; stray$error_code <- 136
  last$datetime <- last$datetime + 900; stray$datetime <- stray$datetime + 900   # the newest reading
  env <- environment(get_network_todo); real <- get("newest_p1_readings", envir = env)
  assign("newest_p1_readings", function(sn) if (sn == "z6-13368") rbind(long, last, stray) else NULL, envir = env)
  withr::defer(assign("newest_p1_readings", real, envir = env))
  todo <- get_network_todo(devices = quiet_devices(), details = parse_device_details(list()))
  faults <- todo[todo$type == "faults", ]
  expect_true(any(faults$station == "zzu_weather" & grepl("^port 1 ", faults$issue)))
  expect_false(any(grepl("^port 9 ", faults$issue)))
})

test_that("a sensor whose serial on ZentraCloud differs from the metadata's is listed", {
  local_test_root()
  p <- read_table("zentra_ports")
  p$sensor_serial[p$unique_id == "t-0010" & p$port == 2] <- "T10-0001"
  write_table("zentra_ports", p, guard = FALSE)
  details <- parse_device_details(list(list(device_id = "z6-13368",
    subscription = list(status = "active", expiration_date = 4e9, auto_renew = TRUE),
    settings = list(logging_interval = 15),
    ports = list(list(port_num = 2, sensor_short_name = "TEROS 10", sensor_serial_number = "T10-0002")))))
  expect_equal(attr(details, "ports")$sensor_serial, "T10-0002")
  todo <- get_network_todo(devices = quiet_devices(), details = details)
  expect_true(any(grepl("port 2: ZentraCloud reports sensor T10-0002, the metadata T10-0001", todo$issue)))
})


test_that("a station last surveyed over a year ago is asked to be surveyed again", {
  local_test_root()
  todo <- get_network_todo(devices = quiet_devices(), details = parse_device_details(list()))
  expect_false(any(grepl("over a year ago", todo$issue)))
  s <- read_table("surveys", remember = FALSE)
  s$measured_on[s$station_id == "bta2_hydro"] <- as.Date("2025-06-01")
  write_table("surveys", s, guard = FALSE)
  todo <- get_network_todo(devices = quiet_devices(), details = parse_device_details(list()))
  expect_equal(todo$issue[grepl("over a year ago", todo$issue)],
               "last surveyed 01 Jun 2025 - over a year ago; survey it again")
  expect_equal(todo$station[grepl("over a year ago", todo$issue)], "bta2_hydro")
})

test_that("the metadata manager's main menu shows the to-do list", {
  local_test_root()
  r <- with_inputs(c("7", "", "q"), metadata_manager())
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "7. What needs attention")
  expect_match(out, "worth a look|Nothing needs attention|FIELD")
})
