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
