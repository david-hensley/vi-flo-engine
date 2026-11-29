################################################################################
#                              STATION PHOTOS                                  #
#                                                                              #
# One photo per station per visit - the station as it was found; a new         #
# station's taken once the installation is finished - named                    #
# station_id_YYYY-MM-DD with the photo's own extension, and kept in            #
# photos/station_photos/.                                                      #
#                                                                              #
# Filing one used to be all typing: emailed to oneself, downloaded, found,     #
# renamed by hand, moved. At the end of a session that logged a visit, the     #
# metadata manager now looks where downloads land, ranks what it finds, shows  #
# the one chosen, and files it - and the same steps are a menu item for        #
# photos that arrive later.                                                    #
################################################################################


# Entries that are not visits: made at a desk, or part of another entry.
# Every other entry in the maintenance log puts someone at the station
PHOTO_NOT_A_VISIT <- c("status_change", "metadata_correction", "metadata_deletion",
                       "device_renamed")

PHOTO_EXTENSIONS <- c("jpg", "jpeg")

# How long after a visit a photo with no date of its own may arrive and
# still be offered for it
PHOTO_ARRIVAL_DAYS <- 14

# At a paired gauge each logger gets its own photo, lettered by its role:
# station_a_YYYY-MM-DD for the primary, _b for the secondary, _c for a
# tertiary - the role at the time of the visit, since roles change
PHOTO_ROLE_LETTERS <- c(primary = "a", secondary = "b", tertiary = "c")


#### Where photos arrive ####

#' The folders a downloaded photo lands in
#'
#' Downloads and the desktop, wherever Windows keeps them - OneDrive moves
#' both, and the registry says where. Read from the user shell folders rather
#' than assumed under the profile, falling back to the profile when the
#' registry cannot be read. Elsewhere, ~/Downloads and ~/Desktop.
#'
#' Set options(viflo.photo_dirs = c(...)) to look somewhere else - the tests
#' do, so they never read a real Downloads folder.
#'
#' @return Character. Existing folders
photo_folders <- function() {
  given <- getOption("viflo.photo_dirs")
  if (!is.null(given)) return(given[dir.exists(given)])

  found <- character(0)
  if (.Platform$OS.type == "windows") {
    key <- "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\User Shell Folders"
    for (v in c("{374DE290-123F-4565-9164-39C4925E467B}", "Desktop")) {
      out <- tryCatch(suppressWarnings(system2("reg", c("query", shQuote(key), "/v", shQuote(v)),
                                               stdout = TRUE, stderr = FALSE)),
                      error = function(e) character(0))
      hit <- grep("REG_(EXPAND_)?SZ", out, value = TRUE)
      if (length(hit) > 0) {
        p <- trimws(sub("^.*REG_(EXPAND_)?SZ\\s+", "", hit[1]))
        # %USERPROFILE% and the like, expanded
        for (var in regmatches(p, gregexpr("%[^%]+%", p))[[1]]) {
          p <- sub(var, gsub("\\\\", "/", Sys.getenv(gsub("%", "", var))), p, fixed = TRUE)
        }
        found <- c(found, gsub("\\\\", "/", p))
      }
    }
    home <- Sys.getenv("USERPROFILE")
    found <- c(found, file.path(home, "Downloads"), file.path(home, "Desktop"),
               file.path(Sys.getenv("OneDrive"), "Desktop"))
  } else {
    found <- c(found, path.expand("~/Downloads"), path.expand("~/Desktop"))
  }
  found <- unique(normalizePath(found[nzchar(found)], winslash = "/", mustWork = FALSE))
  found[dir.exists(found)]
}


#' When a JPEG was taken, from its own record
#'
#' A phone writes the moment of the shot into the file - EXIF DateTimeOriginal
#' - and the file keeps it through email and download, where its modification
#' time does not survive. Read from the bytes directly, so no package is
#' needed. The camera's clock is local time, so it is read as project time.
#'
#' @param path Character
#' @return POSIXct, or NA if the file carries no date
jpeg_taken <- function(path) {
  bytes <- tryCatch(readBin(path, "raw", n = 262144), error = function(e) raw(0))
  n <- length(bytes)
  if (n < 4 || bytes[1] != as.raw(0xFF) || bytes[2] != as.raw(0xD8)) return(as.POSIXct(NA))
  u16 <- function(i, big) {
    v <- as.integer(bytes[i:(i + 1)]); if (big) v[1] * 256 + v[2] else v[2] * 256 + v[1]
  }
  u32 <- function(i, big) {
    v <- as.numeric(as.integer(bytes[i:(i + 3)]))
    if (big) sum(v * 256^(3:0)) else sum(v * 256^(0:3))
  }
  ascii <- function(i, len) rawToChar(bytes[i:(i + len - 1)][bytes[i:(i + len - 1)] != as.raw(0)])

  # Walk the segments to the Exif block
  i <- 3
  tiff <- NA
  while (i + 3 <= n && bytes[i] == as.raw(0xFF)) {
    marker <- as.integer(bytes[i + 1])
    if (marker == 0xDA) break                       # the image itself: no Exif ahead
    len <- u16(i + 2, TRUE)
    if (marker == 0xE1 && i + 9 <= n &&
        identical(rawToChar(bytes[(i + 4):(i + 7)]), "Exif")) {
      tiff <- i + 10
      break
    }
    i <- i + 2 + len
  }
  if (is.na(tiff) || tiff + 8 > n) return(as.POSIXct(NA))

  big <- identical(rawToChar(bytes[tiff:(tiff + 1)]), "MM")
  ifd_tags <- function(off) {
    at <- tiff + off
    if (at + 2 > n) return(NULL)
    k <- u16(at, big)
    lapply(seq_len(k) - 1, function(j) {
      e <- at + 2 + 12 * j
      if (e + 11 > n) return(NULL)
      list(tag = u16(e, big), count = u32(e + 4, big), value = u32(e + 8, big))
    })
  }
  find <- function(tags, id) {
    for (t in tags) if (!is.null(t) && t$tag == id) return(t)
    NULL
  }
  read_date <- function(t) {
    if (is.null(t) || t$count < 19 || tiff + t$value + 18 > n) return(as.POSIXct(NA))
    txt <- tryCatch(ascii(tiff + t$value, 19), error = function(e) "")
    as.POSIXct(txt, format = "%Y:%m:%d %H:%M:%S", tz = PROJECT_TZ)
  }

  ifd0 <- ifd_tags(u32(tiff + 4, big))
  exif <- find(ifd0, 0x8769)
  if (!is.null(exif)) {
    taken <- read_date(find(ifd_tags(exif$value), 0x9003))   # DateTimeOriginal
    if (!is.na(taken)) return(taken)
  }
  read_date(find(ifd0, 0x0132))                            # DateTime, failing that
}


#### Which photo ####

#' The photos that could be from a visit, best first
#'
#' Downloads is full of old pictures, so they are ranked rather than listed:
#' first a photo taken on the visit's day, by its own record; then one with no
#' record - WhatsApp strips it - that arrived in the two weeks after the
#' visit. A photo sent to oneself arrives within days; without the limit, a
#' visit six weeks back would sweep in every picture since.
#' A photo already in the station photos folder is never offered again.
#'
#' @param visit_date Date
#' @param folders Character. Where to look
#' @param filed_dir Character. The station photos folder
#' @return Data frame: path, taken, arrived, rank ("taken that day" or
#'   "arrived since"), newest first within each rank
photo_candidates <- function(visit_date, folders = photo_folders(),
                             filed_dir = tryCatch(wds("station_photos"), error = function(e) NA)) {
  none <- data.frame(path = character(0), taken = as.POSIXct(character(0)),
                     arrived = as.POSIXct(character(0)), rank = character(0),
                     stringsAsFactors = FALSE)
  files <- unlist(lapply(folders, function(d) list.files(d, full.names = TRUE)))
  files <- files[tolower(tools::file_ext(files)) %in% PHOTO_EXTENSIONS & !dir.exists(files)]
  if (length(files) == 0) return(none)

  # Already filed: the same bytes in the station photos folder
  if (!is.na(filed_dir)) {
    filed <- unlist(lapply(photo_filed_dirs(filed_dir), list.files, full.names = TRUE))
    if (length(filed) > 0) {
      same_size <- file.size(files) %in% file.size(filed)
      if (any(same_size)) {
        sums <- unname(tools::md5sum(filed))
        dup <- same_size
        dup[same_size] <- unname(tools::md5sum(files[same_size])) %in% sums
        files <- files[!dup]
      }
    }
  }
  if (length(files) == 0) return(none)

  taken <- do.call(c, lapply(files, jpeg_taken))
  arrived <- file.mtime(files)
  day <- as.Date(visit_date)
  that_day <- !is.na(taken) & as.Date(format(taken, "%Y-%m-%d", tz = PROJECT_TZ)) == day
  start <- as.numeric(as.POSIXct(paste(day, "00:00:00"), tz = PROJECT_TZ))
  since <- !that_day & is.na(taken) & as.numeric(arrived) >= start &
    as.numeric(arrived) < start + (PHOTO_ARRIVAL_DAYS + 1) * 86400
  keep <- that_day | since
  if (!any(keep)) return(none)
  out <- data.frame(path = files[keep], taken = taken[keep], arrived = arrived[keep],
                    rank = ifelse(that_day[keep], "taken that day", "arrived since"),
                    stringsAsFactors = FALSE)
  when <- ifelse(is.na(out$taken), as.numeric(out$arrived), as.numeric(out$taken))
  out[order(out$rank != "taken that day", -when), , drop = FALSE]
}


#' The station a visit's photo is filed under
#'
#' A ZL6 shared by a weather station and a soil moisture station gets one
#' photo, under the weather station's name - the convention the data
#' dictionary records.
#'
#' @param station_id Character
#' @param metadata Data frame of device rows, or NULL to read
#' @return Character station id
photo_station <- function(station_id, metadata = NULL) {
  if (is.null(metadata)) metadata <- load_zentra_metadata()
  if (!grepl("_vwc[0-9]*$", station_id)) return(station_id)
  mine <- metadata[metadata$station_id == station_id &
                     !tolower(metadata$status) %in% TERMINAL_STATUSES, , drop = FALSE]
  for (sn in unique(mine$device_serial)) {
    weather <- grep("_weather$", logger_other_stations(sn, station_id, metadata), value = TRUE)
    if (length(weather) > 0) return(weather[1])
  }
  station_id
}


#' The folders whose photos count as filed
#'
#' The station photos folder - and in the sandbox, the real one as well: the
#' sandbox files into a copy of its own but leaves the photos behind, and
#' without the real folder every visit would look unphotographed.
#'
#' @param filed_dir Character. The station photos folder in use
#' @return Character folders
photo_filed_dirs <- function(filed_dir) {
  real <- getOption("viflo.sandbox")$real_photos
  unique(c(filed_dir, if (!is.null(real) && !is.na(real)) real))
}


#' The name a photo is filed under, without its extension
#'
#' @param letter Character "a", "b", "c" at a paired gauge, or NA
photo_name <- function(station_id, visit_date, letter = NA) {
  paste0(station_id, if (!is.na(letter)) paste0("_", letter), "_", format(as.Date(visit_date)))
}


#' The filed photo for a station on a day, if there is one
#'
#' With a letter, that logger's photo at a paired gauge - or a photo under
#' the station's plain name, which from before the letters covers every
#' logger there that day. Without one, the station's, under its plain name or
#' any letter.
#'
#' @return Character path, or NA
photo_filed <- function(station_id, visit_date, filed_dir = wds("station_photos"), letter = NA) {
  mid <- if (!is.na(letter)) paste0("(_", letter, ")?") else "(_[a-z])?"
  hit <- unlist(lapply(photo_filed_dirs(filed_dir), function(d)
    list.files(d, pattern = paste0("^", station_id, mid, "_", format(as.Date(visit_date)),
                                   "\\.(", paste(PHOTO_EXTENSIONS, collapse = "|"), ")$"),
               full.names = TRUE, ignore.case = TRUE)))
  if (length(hit) == 0) NA_character_ else hit[1]
}


#' The loggers at a paired gauge on a day, each with its photo letter
#'
#' Those with a role, deployed that day - and of those, the ones worked on,
#' when `worked` names them: a logger standing at the gauge while its partner
#' was installed was not visited. None for a station with no roles - a lone
#' gauge, a weather or soil station - which takes one photo.
#'
#' @param worked Character unique_ids of the loggers the day's entries name,
#'   or NULL for every logger there
#' @return Data frame: letter, device_name, device_role
photo_letters <- function(station_id, visit_date, metadata = NULL, worked = NULL) {
  if (is.null(metadata)) metadata <- load_zentra_metadata()
  day <- as.Date(visit_date)
  start <- as.numeric(as.POSIXct(paste(day, "00:00:00"), tz = PROJECT_TZ))
  r <- metadata[metadata$station_id == station_id & !is.na(metadata$device_role) &
                  tolower(metadata$device_role) %in% names(PHOTO_ROLE_LETTERS), , drop = FALSE]
  if (nrow(r) == 0) return(data.frame(letter = character(0), device_name = character(0),
                                      device_role = character(0)))
  on <- as.numeric(r$deploy_datetime) < start + 86400 &
    (is.na(r$end_datetime) | as.numeric(r$end_datetime) >= start)
  r <- r[on, , drop = FALSE]
  paired <- nrow(r) >= 2
  if (!is.null(worked)) r <- r[r$unique_id %in% worked, , drop = FALSE]
  out <- data.frame(letter = unname(PHOTO_ROLE_LETTERS[tolower(r$device_role)]),
                    device_name = r$device_name, device_role = tolower(r$device_role),
                    stringsAsFactors = FALSE)
  if (!paired) return(out[0, , drop = FALSE])
  out[order(out$letter), , drop = FALSE]
}


#' Moves a photo into the station photos folder under its station's name
#'
#' Copied, checked by checksum, then removed from where it was. An existing
#' photo is never overwritten.
#'
#' @param path Character. The photo
#' @param station_id Character. The station it is filed under
#' @param visit_date Date
#' @return Character. The filed path, or a message saying why not
file_station_photo <- function(path, station_id, visit_date,
                               filed_dir = wds("station_photos"), letter = NA) {
  dir.create(filed_dir, recursive = TRUE, showWarnings = FALSE)
  if (!is.na(photo_filed(station_id, visit_date, filed_dir, letter))) {
    return(paste0(photo_name(station_id, visit_date, letter), " is already filed - nothing filed"))
  }
  to <- file.path(filed_dir, paste0(photo_name(station_id, visit_date, letter), ".",
                                    tolower(tools::file_ext(path))))
  if (!file.copy(path, to, copy.date = TRUE)) return(paste0("could not copy ", basename(path)))
  if (unname(tools::md5sum(path)) != unname(tools::md5sum(to))) {
    unlink(to)
    return(paste0("the copy of ", basename(path), " did not match - nothing filed"))
  }
  # In the sandbox the photos folder is a copy that sandbox_end() deletes,
  # but Downloads is the real one - so the photo is copied, never moved
  if (!grepl("viflo-sandbox-", Sys.getenv("VI_FLO_DATA_ROOT"), fixed = TRUE)) unlink(path)
  to
}


#' Opens a photo in the computer's own viewer
#'
#' A last look before anything is renamed. Windows only; elsewhere, and in
#' the tests, it does nothing.
photo_show <- function(path) {
  if (isTRUE(getOption("viflo.no_viewer")) || .Platform$OS.type != "windows") return(invisible(FALSE))
  try(get("shell.exec", envir = baseenv())(normalizePath(path)), silent = TRUE)
  invisible(TRUE)
}


#### Filing, interactively ####

#' A filename cut to fit a column
photo_short <- function(x, width = 34) {
  ifelse(nchar(x) > width, paste0(substr(x, 1, width - 1), "\u2026"), formatC(x, width = -width))
}

#' Files a photo for each of a set of visits
#'
#' For each: one clear candidate is offered on its own; several are listed,
#' newest first, to pick by number - or the digits of the phone's filename
#' typed instead; none, and it says so and takes the digits. The photo chosen
#' opens in the computer's viewer, and is filed on a yes. Enter skips a
#' visit. Whatever is skipped is listed at the end with the exact filename
#' and folder, to file by hand.
#'
#' @param visits Data frame: station_id, visit_date
#' @return Invisibly, the paths filed
ui_file_photos <- function(visits) {
  filed_dir <- wds("station_photos")
  folders <- photo_folders()
  filed <- character(0)
  skipped <- character(0)

  if (!"letter" %in% names(visits)) visits$letter <- NA_character_
  if (!"logger" %in% names(visits)) visits$logger <- NA_character_
  for (k in seq_len(nrow(visits))) {
    st <- visits$station_id[k]; day <- as.Date(visits$visit_date[k]); letter <- visits$letter[k]
    name <- photo_name(st, day, letter)
    cat("\n--- PHOTO: ", st, if (!is.na(letter)) paste0(" ", letter, " (", visits$logger[k], ")"),
        ", visited ", format(day, "%d %b %Y"), " ---\n\n", sep = "")
    cands <- photo_candidates(day, folders, filed_dir)
    every <- unlist(lapply(folders, function(d) list.files(d, full.names = TRUE)))
    every <- every[tolower(tools::file_ext(every)) %in% PHOTO_EXTENSIONS]

    when_of <- function(i) {
      if (!is.na(cands$taken[i])) paste("taken", format(cands$taken[i], "%d %b %H:%M", tz = PROJECT_TZ))
      else paste("arrived", format(cands$arrived[i], "%d %b %H:%M"))
    }
    clear <- nrow(cands) == 1 ||
      (nrow(cands) > 1 && sum(cands$rank == "taken that day") == 1)

    pick <- NA_character_
    if (nrow(cands) == 0) {
      cat("No photo from that day found in ", paste(basename(folders), collapse = " or "), ".\n", sep = "")
    } else if (clear) {
      cat("  ", basename(cands$path[1]), "  (", when_of(1), ")\n\n", sep = "")
      pick <- cands$path[1]
    } else {
      for (i in seq_len(nrow(cands))) {
        cat("  ", i, ". ", photo_short(basename(cands$path[i])), "  ", when_of(i), "\n", sep = "")
      }
      cat("\n")
    }

    repeat {
      if (is.na(pick)) {
        if (nrow(cands) >= 1) {
          cat("Is the photo in this list? Enter its number. If not, and you've copied\n")
          cat("it from your phone to this machine, enter the digits in its name - 2415\n")
          cat("for IMG_2415. Enter to skip: ")
        } else {
          cat("If you've copied the photo from your phone to this machine, enter the\n")
          cat("digits in its name - 2415 for IMG_2415. Enter to skip: ")
        }
        a <- trimws(readline())
        if (!nzchar(a)) break
        if (nrow(cands) >= 1 && grepl("^[0-9]+$", a) && as.integer(a) >= 1 &&
            as.integer(a) <= nrow(cands) && nchar(a) <= 2) {
          pick <- cands$path[as.integer(a)]
        } else {
          hit <- every[grepl(a, basename(every), fixed = TRUE)]
          if (length(hit) == 1) pick <- hit
          else {
            cat("⚠️  ", if (length(hit) == 0) "No photo" else paste(length(hit), "photos"),
                " with '", a, "' in the name\n", sep = "")
            next
          }
        }
      }
      photo_show(pick)
      ok <- ui_yes_no(paste0("Rename ", basename(pick), " to ", name, ".", tolower(tools::file_ext(pick)),
                             " and file it?"), allow_quit = FALSE)
      if (ok == "Y") {
        to <- file_station_photo(pick, st, day, filed_dir, letter)
        if (file.exists(to)) {
          cat("✓ Filed: ", basename(to), "\n", sep = "")
          filed <- c(filed, to)
        } else {
          cat("⚠️  ", to, "\n", sep = "")
        }
        break
      }
      # Not that one: the others, if there are any, to choose from instead
      cands <- cands[cands$path != pick, , drop = FALSE]
      pick <- NA_character_
      if (nrow(cands) > 0) {
        cat("\n")
        for (i in seq_len(nrow(cands))) {
          cat("  ", i, ". ", photo_short(basename(cands$path[i])), "  ", when_of(i), "\n", sep = "")
        }
        cat("\n")
        if (nrow(cands) == 1) cands <- rbind(cands, cands[0, ])
      }
    }
    if (is.na(photo_filed(st, day, filed_dir, letter))) skipped <- c(skipped, name)
  }

  if (length(skipped) > 0) {
    cat("\nNot filed - to file by hand, name each station_id_YYYY-MM-DD and put it in\n")
    cat("     ", filed_dir, "\n", sep = "")
    for (s in skipped) cat("  ", s, ".jpg\n", sep = "")
  }
  invisible(filed)
}


#' The visits in a set of maintenance entries that want a photo
#'
#' One per station and day, under the station the photo is filed by, and not
#' already photographed. Desk entries are not visits.
#'
#' At a paired gauge, one line per logger there that day, lettered by role.
#'
#' @param entries Data frame of maintenance log rows
#' @return Data frame: station_id, visit_date, letter (NA but at a paired
#'   gauge), logger (its name)
photo_visits <- function(entries, metadata = NULL) {
  none <- data.frame(station_id = character(0), visit_date = as.Date(character(0)),
                     letter = character(0), logger = character(0))
  if (is.null(entries) || nrow(entries) == 0) return(none)
  entries <- entries[!entries$action_type %in% PHOTO_NOT_A_VISIT, , drop = FALSE]
  if (nrow(entries) == 0) return(none)
  if (is.null(metadata)) metadata <- load_zentra_metadata()
  filed_dir <- tryCatch(wds("station_photos"), error = function(e) NA)
  st <- vapply(entries$station_id, photo_station, character(1), metadata = metadata, USE.NAMES = FALSE)
  day <- as.Date(entries$field_visit_date)
  v <- unique(data.frame(station_id = st, visit_date = day, stringsAsFactors = FALSE))
  # A paired gauge's visit becomes one line per logger worked on that day
  rows <- lapply(seq_len(nrow(v)), function(k) {
    worked <- if ("unique_id" %in% names(entries)) {
      unique(entries$unique_id[st == v$station_id[k] & day == v$visit_date[k]])
    } else NULL
    l <- photo_letters(v$station_id[k], v$visit_date[k], metadata, worked)
    if (nrow(l) == 0 && nrow(photo_letters(v$station_id[k], v$visit_date[k], metadata)) > 0) {
      # A paired gauge whose entries name no logger of its pair: nothing to ask
      data.frame(station_id = character(0), visit_date = as.Date(character(0)),
                 letter = character(0), logger = character(0))
    } else if (nrow(l) == 0) {
      data.frame(station_id = v$station_id[k], visit_date = v$visit_date[k],
                 letter = NA_character_, logger = NA_character_, stringsAsFactors = FALSE)
    } else {
      data.frame(station_id = v$station_id[k], visit_date = v$visit_date[k],
                 letter = l$letter, logger = l$device_name, stringsAsFactors = FALSE)
    }
  })
  v <- do.call(rbind, rows)
  if (!is.na(filed_dir)) {
    v <- v[is.na(mapply(photo_filed, v$station_id, v$visit_date, letter = v$letter,
                        MoreArgs = list(filed_dir = filed_dir))), , drop = FALSE]
  }
  v[order(v$visit_date, v$station_id, decreasing = c(TRUE, FALSE), method = "radix"), , drop = FALSE]
}


#' File station photos, from the menu - for photos that arrive after a session
#'
#' Lists the visits of the last sixty days with no photo yet, newest first;
#' one picked goes through the same steps as at the end of a session.
#'
#' @return Invisibly, the paths filed
ui_file_photos_menu <- function() {
  cat("\n============================================\n")
  cat("  File Station Photos\n")
  cat("============================================\n")
  if (is.null(tryCatch(wds("station_photos"), error = function(e) NULL))) {
    cat("\nThis machine has not moved its station photos to their new folder yet.\n")
    cat("Run tools/migrations/migrate_station_photos_v2.10.R first.\n")
    return(invisible(character(0)))
  }
  log <- load_maintenance_log()
  recent <- log[as.Date(log$field_visit_date) >= Sys.Date() - 60, , drop = FALSE]
  visits <- photo_visits(recent)
  if (nrow(visits) == 0) {
    cat("\nEvery visit of the last sixty days has its photo.\n")
    return(invisible(character(0)))
  }
  labels <- paste0(format(visits$visit_date, "%Y-%m-%d"), "  ", visits$station_id,
                   ifelse(is.na(visits$letter), "", paste0(" ", visits$letter, " (", visits$logger, ")")))
  cat("\nVisits of the last sixty days with no photo yet:\n\n")
  pick <- ui_select_from_menu("Which visit?", labels)
  if (is.null(pick)) return(invisible(character(0)))
  ui_file_photos(visits[match(pick, labels), , drop = FALSE])
}
