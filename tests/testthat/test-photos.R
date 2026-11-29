# Filing station photos: when a photo was taken, which photos could be from a
# visit, and the filing itself, at the end of a session and from the menu.

#' A small JPEG carrying the moment it was taken, as a phone writes it
fake_jpeg <- function(path, taken = NULL, big_endian = FALSE) {
  u16 <- function(x) if (big_endian) as.raw(c(x %/% 256, x %% 256)) else as.raw(c(x %% 256, x %/% 256))
  u32 <- function(x) { b <- as.raw(c(x %% 256, (x %/% 256) %% 256, (x %/% 65536) %% 256, x %/% 16777216))
                       if (big_endian) rev(b) else b }
  body <- raw(0)
  if (!is.null(taken)) {
    # IFD0 at 8: one entry pointing to the Exif IFD at 26; that IFD's one
    # entry, DateTimeOriginal, points to the text at 44
    tiff <- c(charToRaw(if (big_endian) "MM" else "II"), u16(42), u32(8),
              u16(1), u16(0x8769), u16(4), u32(1), u32(26), u32(0),
              u16(1), u16(0x9003), u16(2), u32(20), u32(44), u32(0),
              charToRaw(taken), as.raw(0))
    app1 <- c(charToRaw("Exif"), as.raw(c(0, 0)), tiff)
    body <- c(as.raw(c(0xFF, 0xE1)), as.raw(c((length(app1) + 2) %/% 256, (length(app1) + 2) %% 256)), app1)
  }
  pixels <- charToRaw(paste(basename(path), taken))
  writeBin(c(as.raw(c(0xFF, 0xD8)), body, as.raw(c(0xFF, 0xDA, 0x00, 0x02)), pixels,
             as.raw(c(0xFF, 0xD9))), path)
  path
}
downloads <- function() getOption("viflo.photo_dirs")[1]
arrived <- function(path, when) { Sys.setFileTime(path, as.POSIXct(when, tz = PROJECT_TZ)); path }

test_that("the moment a photo was taken is read from the file, either byte order", {
  local_test_root()
  a <- fake_jpeg(file.path(tempdir(), "IMG_4127.jpg"), "2026:11:25 10:42:00")
  b <- fake_jpeg(file.path(tempdir(), "IMG_4128.jpg"), "2026:11:25 10:43:00", big_endian = TRUE)
  expect_equal(format(jpeg_taken(a), "%Y-%m-%d %H:%M"), "2026-11-25 10:42")
  expect_equal(format(jpeg_taken(b), "%Y-%m-%d %H:%M"), "2026-11-25 10:43")
  expect_true(is.na(jpeg_taken(fake_jpeg(file.path(tempdir(), "plain.jpg")))))
  writeLines("not a picture", f <- file.path(tempdir(), "notes.jpg"))
  expect_true(is.na(jpeg_taken(f)))
})

test_that("photos are ranked: taken that day first, then arrived since; older ones and filed ones are left out", {
  local_test_root()
  d <- downloads()
  fake_jpeg(file.path(d, "IMG_4127.jpg"), "2026:11:25 10:42:00")                         # that day
  arrived(fake_jpeg(file.path(d, "emailed.jpg")), "2026-11-25 19:00:00")                  # no record, arrived since
  arrived(fake_jpeg(file.path(d, "old.jpg")), "2026-09-01 12:00:00")                      # arrived long before
  arrived(fake_jpeg(file.path(d, "IMG_3001.jpg"), "2026:08:02 09:00:00"), "2026-11-26 08:00:00")  # taken another day
  writeLines("x", file.path(d, "readme.txt"))
  c1 <- photo_candidates(as.Date("2026-11-25"))
  expect_equal(basename(c1$path), c("IMG_4127.jpg", "emailed.jpg"))
  expect_equal(c1$rank, c("taken that day", "arrived since"))

  # Already in the station photos folder, under any name: not offered again
  file.copy(file.path(d, "IMG_4127.jpg"), file.path(wds("station_photos"), "sr1_hydro_2026-11-25.jpg"))
  expect_equal(basename(photo_candidates(as.Date("2026-11-25"))$path), "emailed.jpg")
})

test_that("a shared logger's photo goes under its weather station; anything else under its own", {
  local_test_root()
  expect_equal(photo_station("uvi_vwc1"), "uvi_weather")
  expect_equal(photo_station("zzu_vwc1"), "zzu_weather")
  expect_equal(photo_station("zzv_vwc1"), "zzv_vwc1")
  expect_equal(photo_station("bta2_hydro"), "bta2_hydro")
})

test_that("a session's visits want one photo per station and day; desk entries are not visits", {
  local_test_root()
  e <- data.frame(station_id = c("uvi_weather", "uvi_vwc1", "zzv_vwc1", "bta2_hydro"),
                  field_visit_date = c("2026-11-25", "2026-11-25", "2026-11-25", "2026-11-25"),
                  action_type = c("download", "download", "status_change", "inspection"),
                  stringsAsFactors = FALSE)
  v <- photo_visits(e)
  expect_setequal(v$station_id, c("uvi_weather", "bta2_hydro"))
  file.create(file.path(wds("station_photos"), "bta2_hydro_2026-11-25.jpg"))
  expect_equal(photo_visits(e)$station_id, "uvi_weather")
})

test_that("one clear photo is offered on its own, shown, renamed and moved on a yes", {
  local_test_root()
  src <- fake_jpeg(file.path(downloads(), "IMG_4127.jpg"), "2026:11:25 10:42:00")
  bytes <- readBin(src, "raw", 1e5)
  r <- with_inputs("Y", ui_file_photos(data.frame(station_id = "sr1_hydro",
                                                  visit_date = as.Date("2026-11-25"))))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "IMG_4127.jpg  (taken 25 Nov 10:42)", fixed = TRUE)
  expect_match(out, "Rename IMG_4127.jpg to sr1_hydro_2026-11-25.jpg and file it?", fixed = TRUE)
  filed <- file.path(wds("station_photos"), "sr1_hydro_2026-11-25.jpg")
  expect_true(file.exists(filed))
  expect_identical(readBin(filed, "raw", 1e5), bytes)
  expect_false(file.exists(src))
})

test_that("several are listed to pick by number, or by the digits of the phone's filename", {
  local_test_root()
  d <- downloads()
  arrived(fake_jpeg(file.path(d, "IMG_4127.jpg")), "2026-11-25 18:00:00")
  arrived(fake_jpeg(file.path(d, "IMG_4130.jpg")), "2026-11-25 18:05:00")
  visit <- data.frame(station_id = "sr1_hydro", visit_date = as.Date("2026-11-25"))
  r <- with_inputs(c("2", "Y"), ui_file_photos(visit))
  expect_match(paste(r$output, collapse = "\n"), "1. IMG_4130.jpg")       # newest first
  expect_true(file.exists(file.path(wds("station_photos"), "sr1_hydro_2026-11-25.jpg")))
  expect_true(file.exists(file.path(d, "IMG_4130.jpg")))                  # the other one stays

  visit2 <- data.frame(station_id = "sr2_hydro", visit_date = as.Date("2026-11-25"))
  with_inputs(c("4130", "Y"), ui_file_photos(visit2))
  expect_true(file.exists(file.path(wds("station_photos"), "sr2_hydro_2026-11-25.jpg")))
})

test_that("none found: it says so, takes the digits, and Enter skips with the name to file by hand", {
  local_test_root()
  arrived(fake_jpeg(file.path(downloads(), "IMG_0007.jpg")), "2026-01-01 12:00:00")   # long before
  visit <- data.frame(station_id = "sr1_hydro", visit_date = as.Date("2026-11-25"))
  r <- with_inputs("", ui_file_photos(visit))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "No photo from that day found")
  expect_match(out, "sr1_hydro_2026-11-25.jpg", fixed = TRUE)
  expect_match(out, wds("station_photos"), fixed = TRUE)
  # The digits still reach a photo the ranking left out
  r <- with_inputs(c("0007", "Y"), ui_file_photos(visit))
  expect_true(file.exists(file.path(wds("station_photos"), "sr1_hydro_2026-11-25.jpg")))
})

test_that("an existing photo is never overwritten", {
  local_test_root()
  writeLines("the first", existing <- file.path(wds("station_photos"), "sr1_hydro_2026-11-25.jpg"))
  src <- fake_jpeg(file.path(downloads(), "IMG_4127.jpg"), "2026:11:25 10:42:00")
  msg <- file_station_photo(src, "sr1_hydro", as.Date("2026-11-25"))
  expect_match(msg, "already filed")
  expect_equal(readLines(existing), "the first")
  expect_true(file.exists(src))
})

test_that("the end of a session that logged a visit offers to file its photo", {
  local_test_root()
  # "Enter for today" is the computer's date, so the photo is taken on it
  today <- Sys.Date()
  fake_jpeg(file.path(downloads(), "IMG_5000.jpg"), paste(format(today, "%Y:%m:%d"), "12:00:00"))
  answers <- c("1", "1", "", pick <- as.character(match("zzb_hydro",
                 vapply(get_station_list(), `[[`, character(1), "station_id"))),
               "1", "1", "", "1", "Y", "Y", "Y",   # device, inspection, details, DAH, status kept, confirm, record ok
               "2",                                # that was the whole visit
               "N",                                # nothing else
               "Y", "Y")                           # file the photos now; this one
  r <- with_inputs(answers, metadata_manager())
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "One per station, as you found it - one per logger at a paired gauge: zzb_hydro")
  expect_true(file.exists(file.path(wds("station_photos"), paste0("zzb_hydro_", format(today), ".jpg"))))
})

test_that("'File station photos' lists recent visits with no photo yet", {
  local_test_root()
  create_maintenance_entry(field_visit_date = format(local_date(Sys.time()) - 3), station_id = "zzb_hydro",
                           device_serial = "21652379", action_type = "inspection",
                           details = "In good order", logged_by = "DAH")
  r <- with_inputs(c("5", "1", "", "q"), metadata_manager())
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "5. File station photos", fixed = TRUE)
  expect_match(out, paste0(format(local_date(Sys.time()) - 3), "  zzb_hydro"), fixed = TRUE)
  expect_match(out, "No photo from that day found")
})

test_that("in the sandbox a photo is copied, so the real one survives sandbox_end()", {
  root <- local_test_root()
  sandbox <- file.path(dirname(root), paste0("viflo-sandbox-", basename(root)))
  file.rename(root, sandbox)
  withr::defer(file.rename(sandbox, root))
  withr::local_envvar(VI_FLO_DATA_ROOT = sandbox)
  dm <- read.csv(file.path(sandbox, "datamap_engine.csv"), stringsAsFactors = FALSE)
  dm$absolute_path <- sub(root, sandbox, dm$absolute_path, fixed = TRUE)
  write.csv(dm, file.path(sandbox, "datamap_engine.csv"), row.names = FALSE)
  src <- fake_jpeg(file.path(tempdir(), "IMG_9000.jpg"), "2026:11:25 10:42:00")
  to <- file_station_photo(src, "sr1_hydro", as.Date("2026-11-25"))
  expect_true(file.exists(to))
  expect_true(file.exists(src))
})

test_that("in the sandbox, a visit photographed in the real folder is not asked about", {
  local_test_root()
  real <- withr::local_tempdir()
  file.create(file.path(real, "bta2_hydro_2026-11-25.jpg"))
  withr::local_options(viflo.sandbox = list(real_photos = real))
  e <- data.frame(station_id = c("bta2_hydro", "zzb_hydro"), field_visit_date = "2026-11-25",
                  action_type = "inspection", stringsAsFactors = FALSE)
  expect_equal(photo_visits(e)$station_id, "zzb_hydro")
  # And a photo already in the real folder is not offered again
  src <- fake_jpeg(file.path(downloads(), "IMG_4127.jpg"), "2026:11:25 10:42:00")
  file.copy(src, file.path(real, "zzb_hydro_2026-10-01.jpg"))
  expect_equal(nrow(photo_candidates(as.Date("2026-11-25"))), 0)
})

test_that("a paired gauge wants a photo of each logger, lettered by its role that day", {
  local_test_root()
  e <- data.frame(station_id = "bta2_hydro", field_visit_date = "2026-11-25",
                  action_type = "inspection", stringsAsFactors = FALSE)
  v <- photo_visits(e)
  expect_equal(v$letter, c("a", "b"))
  expect_equal(v$logger, c("testa", "testb"))        # testa is the primary
  # One logger's photo filed: only the other is still wanted
  file.create(file.path(wds("station_photos"), "bta2_hydro_a_2026-11-25.jpeg"))
  expect_equal(photo_visits(e)$letter, "b")
  # A photo under the plain name, from before the letters, covers both
  file.create(file.path(wds("station_photos"), "bta2_hydro_2026-10-14.jpeg"))
  e2 <- transform(e, field_visit_date = "2026-10-14")
  expect_equal(nrow(photo_visits(e2)), 0)
})

test_that("a paired gauge's photo is filed under its logger's letter", {
  local_test_root()
  fake_jpeg(file.path(downloads(), "IMG_4127.jpg"), "2026:11:25 10:42:00")
  e <- data.frame(station_id = "bta2_hydro", field_visit_date = "2026-11-25",
                  action_type = "inspection", stringsAsFactors = FALSE)
  r <- with_inputs(c("Y", ""), ui_file_photos(photo_visits(e)))   # a: filed; b: skipped
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "--- PHOTO: bta2_hydro a (testa), visited 25 Nov 2026 ---", fixed = TRUE)
  expect_true(file.exists(file.path(wds("station_photos"), "bta2_hydro_a_2026-11-25.jpg")))
  expect_match(out, "bta2_hydro_b_2026-11-25.jpg", fixed = TRUE)   # left to file by hand
})

test_that("a lone gauge, a weather station and a soil station take one photo, with no letter", {
  local_test_root()
  expect_equal(nrow(photo_letters("zzb_hydro", "2026-11-25")), 0)
  expect_equal(nrow(photo_letters("uvi_weather", "2026-11-25")), 0)
  expect_equal(nrow(photo_letters("zzv_vwc1", "2026-11-25")), 0)
})

test_that("at a paired gauge, only the loggers worked on that day want a photo", {
  local_test_root()
  e <- data.frame(station_id = "bta2_hydro", field_visit_date = "2026-11-25",
                  unique_id = "t-0002", action_type = "device_added", stringsAsFactors = FALSE)
  v <- photo_visits(e)
  expect_equal(v$letter, "b")
  expect_equal(v$logger, "testb")
  # Both named, both wanted
  e2 <- rbind(e, transform(e, unique_id = "t-0001", action_type = "inspection"))
  expect_equal(photo_visits(e2)$letter, c("a", "b"))
})

test_that("a photo with no date of its own is offered only if it arrived within two weeks of the visit", {
  local_test_root()
  d <- downloads()
  arrived(fake_jpeg(file.path(d, "WhatsApp Image 2026-10-20 at 8.42.38 AM.jpeg")), "2026-10-20 19:00:00")
  arrived(fake_jpeg(file.path(d, "late.jpg")), "2026-11-20 19:00:00")
  c1 <- photo_candidates(as.Date("2026-10-16"))
  expect_equal(basename(c1$path), "WhatsApp Image 2026-10-20 at 8.42.38 AM.jpeg")
  arrived(fake_jpeg(file.path(d, "IMG-20261021-WA0024.jpg")), "2026-10-21 09:00:00")
  # A long name is cut to fit, so the date beside it stays readable
  r <- with_inputs("", ui_file_photos(data.frame(station_id = "srl1_pond",
                                                 visit_date = as.Date("2026-10-16"))))
  out <- paste(r$output, collapse = "\n")
  expect_match(out, "WhatsApp Image 2026-10-20 at 8.42\u2026  arrived 20 Oct", fixed = TRUE)
  expect_match(out, "Is the photo in this list? Enter its number.", fixed = TRUE)
  expect_match(out, "2415\nfor IMG_2415", fixed = TRUE)
})

