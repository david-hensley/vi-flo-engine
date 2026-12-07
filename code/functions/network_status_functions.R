################################################################################
#                            NETWORK STATUS                                    #
#                                                                              #
# What needs attention across the network, in one place. A logger that stopped #
# reporting three weeks ago, a battery at 12%, a HOBO about to fill, a station #
# whose ports were never configured - none of these announce themselves, and   #
# all of them are already answerable from metadata and the API.                #
#                                                                              #
# FIRST PASS. The thresholds are guesses and the checks are the obvious ones;  #
# expect to argue with both. Built as a function rather than an email so there #
# is something to argue WITH - the email can send the same list later without  #
# any of this changing.                                                        #
#                                                                              #
# Extreme or implausible readings are deliberately absent. That needs reading  #
# the data and a notion of plausible, which is quality control, and belongs    #
# with processing rather than here.                                            #
################################################################################


#' What the archive says about each deployment
#'
#' Worked out from download_log.csv each time it is asked, never stored: how
#' far the archive reaches for the deployment, when its logger was last
#' downloaded, and its battery as that download found it. Each comes from the
#' files of the deployment's own logger that overlap the deployment - a logger
#' that served a station before is not credited with readings from then, which
#' is how sgm2_hydro's new logger once showed a last reading from its Reef Bay
#' years.
#'
#' @param rows Data frame of device_metadata rows
#' @param dl Data frame from load_download_log(), or NULL to read
#' @return Data frame, one row per input row: unique_id, data_to,
#'   last_download (UTC), battery, battery_as_of (UTC)
deployment_activity <- function(rows, dl = NULL) {
  n <- nrow(rows)
  out <- data.frame(unique_id = rows$unique_id,
                    data_to = as.POSIXct(rep(NA, n), tz = PROJECT_TZ),
                    last_download = as.POSIXct(rep(NA, n), tz = "UTC"),
                    battery = rep(NA_real_, n),
                    battery_as_of = as.POSIXct(rep(NA, n), tz = "UTC"),
                    stringsAsFactors = FALSE)
  if (n == 0) return(out)
  if (is.null(dl)) dl <- tryCatch(load_download_log(), error = function(e) NULL)
  if (is.null(dl) || nrow(dl) == 0) return(out)
  stamp <- as.POSIXct(dl$timestamp_utc, tz = "UTC")

  for (i in seq_len(n)) {
    from <- rows$deploy_datetime[i]
    to   <- if ("end_datetime" %in% names(rows)) rows$end_datetime[i] else NA
    mine <- which(dl$device_serial == rows$device_serial[i] & !is.na(dl$end_date) &
                    (is.na(from) | dl$end_date >= from) &
                    (is.na(to) | dl$start_date <= to))
    if (length(mine) == 0) next
    last <- max(dl$end_date[mine])
    if (!is.na(to) && last > to) last <- to
    out$data_to[i] <- last
    out$last_download[i] <- max(stamp[mine], na.rm = TRUE)
    b <- mine[!is.na(dl$battery[mine])]
    if (length(b) > 0) {
      newest <- b[which.max(dl$end_date[b])]
      out$battery[i] <- dl$battery[newest]
      out$battery_as_of[i] <- stamp[newest]
    }
  }
  out
}


#' What needs attention across the network
#'
#' Gathers; does not print. print_network_todo() renders, so a digest or a
#' dashboard can use the same findings without a console.
#'
#' @param devices Optional data frame from zc_list_devices(), to save a call
#' @return Data frame: station, device, severity, issue, type
get_network_todo <- function(devices = NULL, details = NULL) {

  found <- list()
  add <- function(station, device, severity, issue, type) {
    found[[length(found) + 1]] <<- data.frame(
      station = station, device = device, severity = severity,
      issue = issue, type = type, stringsAsFactors = FALSE)
  }

  meta <- tryCatch(load_zentra_metadata(), error = function(e) NULL)
  if (is.null(meta)) {
    return(data.frame(station = NA, device = NA, severity = "error",
                      issue = "could not read device_metadata.csv",
                      type = "error", stringsAsFactors = FALSE))
  }

  active <- meta[!tolower(meta$status) %in% TERMINAL_STATUSES, , drop = FALSE]
  act <- deployment_activity(active)

  now <- Sys.time()

  #### 1. Cloud devices that have stopped reporting ####
  # Asked of the API rather than of last_update, which is only as current as
  # the last thing that happened to write it.
  api_error <- NA_character_
  if (is.null(devices)) {
    devices <- tryCatch(
      zc_call("zc_list_devices", expand = "max_min_timestamp"),
      error = function(e) { api_error <<- conditionMessage(e); NULL })
  }

  # A failed call used to return NULL and the checks below simply found
  # nothing - so a dead API key read as "every device is fine", which is the
  # worst way for a check to fail. It took six days of a station being down
  # before anyone noticed the silence was the tool and not the network.
  if (is.null(devices)) {
    add(NA_character_, NA_character_, "high",
        paste0("could not reach ZentraCloud - reporting and ",
               "unestablished devices were NOT checked",
               if (!is.na(api_error)) paste0(" (", substr(api_error, 1, 60), ")")
               else ""),
        "error")
  }

  # When each station was last offloaded by hand, for telling a local
  # station's own report from the upload of its latest offload
  mlog <- tryCatch(load_maintenance_log(), error = function(e) NULL)
  dl_rows <- if (is.null(mlog)) NULL else mlog[mlog$action_type %in% "download", , drop = FALSE]
  last_offload <- function(station) {
    d <- if (is.null(dl_rows)) character(0) else dl_rows$field_visit_date[dl_rows$station_id == station]
    if (length(d) == 0) NA else max(as.Date(d))
  }

  if (!is.null(devices) && nrow(devices) > 0) {
    for (i in seq_len(nrow(devices))) {
      sn   <- devices$device_id[i]
      last <- devices$last_measurement[i]
      if (is.na(last)) next

      hours <- as.numeric(difftime(now, last, units = "hours"))
      # Current deployments only. A retired logger going quiet is what a
      # retired logger should do, and one VI-FLO has no row for is listed
      # under NOT IN METADATA
      row <- active[active$device_serial == sn, , drop = FALSE]
      if (nrow(row) == 0 || is.na(row$station_id[1])) next
      station <- row$station_id[1]

      # Silence that is already known. A defunct logger is listed under KNOWN
      # BROKEN, with the date it was last seen; a local one is out of
      # cellular service, and silent between offloads by definition.
      # ZentraCloud goes on listing a dead logger with its last reading, so
      # without this each appeared twice, or every week for being local
      # A local station heard from by itself: a newest reading more than a day
      # after its last offload - which a phone upload of that offload cannot
      # explain - and from the last three days. The status is a person's
      # account of the station, so it is only suggested, never changed
      if (any(tolower(row$status) %in% "local") && hours < 24 * 3) {
        off <- last_offload(station)
        off_end <- if (is.na(off)) NA else
          as.POSIXct(paste(off + 1, "00:00:00"), tz = PROJECT_TZ) + 86400
        if (is.na(off) || as.numeric(last) > as.numeric(off_end)) {
          add(station, sn, "low",
              paste0("marked local, but reached ZentraCloud ",
                     if (hours < 48) paste0(round(hours), " hours") else paste0(round(hours / 24), " days"),
                     " ago with ", if (is.na(off)) "no offload logged"
                     else paste0("no offload since ", format(off, "%d %b")),
                     " - consider setting it back to online"), "status")
        }
      }
      if (any(tolower(row$status) %in% SILENT_STATUSES)) next

      if (hours > 24 * 7) {
        add(station, sn, "high",
            paste0("no readings for ", round(hours / 24), " days"), "reporting")
      } else if (hours > 24) {
        add(station, sn, "medium",
            paste0("no readings for ", round(hours), " hours"), "reporting")
      }
    }

    #### 2. On the ZentraCloud account, but VI-FLO has no row for it ####
    # Named as ZentraCloud names it - the serial alone means nothing to
    # anyone - with the serial after, which is what adding it would need
    known <- known_unattributed_loggers()
    unknown <- which(!devices$device_id %in% c(meta$device_serial, known))
    for (i in unknown) {
      last <- devices$last_measurement[i]
      when <- if (is.na(last)) "no readings" else {
        h <- as.numeric(difftime(now, last, units = "hours"))
        paste0("last reading ", if (h < 48) paste0(round(h), " hours") else
          paste0(round(h / 24), " days"), " ago")
      }
      shown <- device_display_name(devices$device_id[i], meta = meta[0, ], devices = devices)
      add("(none)", shown, "medium",
          paste0(if (shown != devices$device_id[i]) paste0(devices$device_id[i], " - ") else "",
                 "on ZentraCloud, ", when), "not in metadata")
    }
  }

  #### 2a. Subscriptions and settings ####
  # Each current logger's subscription, from ZentraCloud: one inactive at
  # once, one lapsing within 30 days that will not renew by itself a month
  # ahead. And its settings against the metadata: a logging interval that
  # differs from interval_min, and a change sent but not yet confirmed by
  # the logger - which an inactive subscription blocks. A defunct logger is
  # left out of both: it is under KNOWN BROKEN, and once revived its other
  # issues are dealt with as a live station's. A local one keeps its
  # subscription - a phone upload needs one - but a change waiting for it is
  # expected, since it confirms changes only at a visit
  det_error <- NA_character_
  if (is.null(details)) {
    details <- tryCatch(zc_device_details(),
                        error = function(e) { det_error <<- conditionMessage(e); NULL })
  }
  if (is.null(details)) {
    add("", NA_character_, "high",
        paste0("could not reach ZentraCloud - subscriptions and settings were NOT checked",
               if (!is.na(det_error)) paste0(" (", substr(det_error, 1, 60), ")") else ""),
        "subscription")
  } else {
    skip <- known_unattributed_loggers()
    ports_now <- tryCatch({
      p <- load_zentra_ports_data()
      p[is.na(p$valid_to), , drop = FALSE]
    }, error = function(e) NULL)
    if (is.null(ports_now)) ports_now <- data.frame(sn = character(0), port = integer(0),
                                                    sensor_serial = character(0), status = character(0))
    for (k in seq_len(nrow(details))) {
      d <- details[k, ]
      row <- active[active$device_serial %in% d$device_serial, , drop = FALSE]
      if (nrow(row) == 0 || is.na(row$station_id[1]) || d$device_serial %in% skip) next
      if (all(tolower(row$status) %in% "defunct")) next
      station <- row$station_id[1]
      local_logger <- any(tolower(row$status) %in% "local")

      if (d$sub_status %in% "inactive") {
        add(station, d$device_serial, "high", "subscription inactive - renew it on ZentraCloud", "subscription")
      } else if (d$sub_status %in% "active" && !isTRUE(d$auto_renew) && !is.na(d$paid_through) &&
                 as.numeric(d$paid_through - Sys.Date()) <= 30) {
        add(station, d$device_serial, "medium",
            paste0("subscription paid through ", format(d$paid_through, "%d %b %Y"),
                   ", and does not renew automatically"), "subscription")
      }

      recorded <- unique(stats::na.omit(row$interval_min))
      if (length(recorded) == 1 && !is.na(d$interval_min) && d$interval_min != recorded &&
          !(d$pending_interval %in% recorded)) {
        add(station, d$device_serial, "medium",
            paste0("logs every ", d$interval_min, " minutes on ZentraCloud; interval_min says ", recorded),
            "status")
      }
      # A sensor swapped with no port change recorded: ZentraCloud reports a
      # different serial on a port than the metadata. Not for a local logger,
      # whose report is only as fresh as its last visit
      cloud_ports <- attr(details, "ports")
      if (!local_logger && !is.null(cloud_ports) && nrow(cloud_ports) > 0) {
        recorded <- ports_now[ports_now$sn %in% d$device_serial & !is.na(ports_now$sensor_serial) &
                                !ports_now$status %in% c("defunct", "excluded"), , drop = FALSE]
        for (j in seq_len(nrow(recorded))) {
          said <- cloud_ports$sensor_serial[cloud_ports$device_serial == d$device_serial &
                                              cloud_ports$port %in% recorded$port[j]]
          said <- said[!is.na(said) & nzchar(said)]
          if (length(said) && !recorded$sensor_serial[j] %in% said) {
            add(station, d$device_serial, "medium",
                paste0("port ", recorded$port[j], ": ZentraCloud reports sensor ", said[1],
                       ", the metadata ", recorded$sensor_serial[j], " - swapped without a port change?"),
                "status")
          }
        }
      }
      waiting <- c(if (!is.na(d$pending_interval))
                     paste0("logging interval ", d$interval_min, " to ", d$pending_interval, " minutes"),
                   if (nzchar(d$pending_other)) d$pending_other,
                   if (!is.na(d$host_pending)) paste0("a move to ", d$host_pending))
      if (length(waiting) && !local_logger) {
        add(station, d$device_serial, if (nzchar(d$blockers)) "medium" else "low",
            paste0("waiting for the logger to confirm ", paste(waiting, collapse = "; "),
                   if (nzchar(d$blockers)) paste0(" - blocked: ", gsub("_", " ", d$blockers))),
            "status")
      }
    }
  }

  #### 2c. What each logger's newest readings say ####
  # A weather station off level, and a sensor whose latest reading carries an
  # error code - both field work, under SENSOR FAULTS - ZentraCloud's own report of a fault, passed through in
  # METER's words. From each current ZL6's newest Product 1 file, which the
  # job has just fetched: no history read, nothing asked of ZentraCloud
  live <- active[!tolower(active$status) %in% "defunct" & grepl("^z6-", active$device_serial), , drop = FALSE]
  if (nrow(live) > 0) {
    labels <- error_code_labels()
    win <- tryCatch(deployment_windows(meta), error = function(e) NULL)
    pwin <- tryCatch(port_windows(), error = function(e) NULL)
    for (sn in unique(live$device_serial)) {
      long <- tryCatch(newest_p1_readings(sn), error = function(e) NULL)
      if (is.null(long) || nrow(long) == 0) next
      rows <- live[live$device_serial == sn, , drop = FALSE]
      weather <- rows$station_id[tolower(rows$station_type) %in% "weather"]
      if (length(weather) > 0) {
        t <- tilt_from_readings(long)
        if (!is.null(t) && any(abs(t) > TILT_LIMIT_DEG)) {
          add(weather[1], sn, "medium",
              paste0("ATMOS 41 off level - ", paste0(names(t), " ", sprintf("%.1f", t), "\u00b0", collapse = ", "),
                     "; more than ", TILT_LIMIT_DEG, "\u00b0 wants releveling"), "faults")
        }
      }
      # A fault is listed under the station its port belongs to. A port that
      # belongs to none - set up on ZentraCloud with nothing VI-FLO records
      # on it - is nobody's sensor, and its errors are not listed
      f <- sensor_faults(long, labels)
      for (k in seq_len(nrow(f))) {
        st <- if (is.na(f$port[k])) rows$station_id[1] else if (is.null(win)) NA_character_ else
          tryCatch(resolve_readings(sn, f$port[k], f$datetime[k], win, pwin)$station_id[1],
                   error = function(e) NA_character_)
        if (is.na(st)) next
        add(st, sn, "medium", f$issue[k], "faults")
      }
    }
  }

  #### 2b. In the archive, but VI-FLO has no row for it ####
  # Downloaded once - a full-history export, a logger since gone from the
  # account - and attributed to nothing
  dl <- tryCatch(load_download_log(), error = function(e) NULL)
  if (!is.null(dl)) {
    archived <- setdiff(unique(dl$device_serial[!is.na(dl$device_serial)]),
                        c(meta$device_serial, if (!is.null(devices)) devices$device_id,
                          known_unattributed_loggers()))
    for (sn in sort(archived)) {
      add("(none)", sn, "low", "in the archive only, no longer on ZentraCloud",
          "not in metadata")
    }
  }

  #### 3. Battery ####
  # Written by every download from port 7 of what it fetched, so this is as
  # fresh as the data. It used to come from whatever last happened to write it,
  # which meant a device could sit at a January value while this check tried to
  # warn about low batteries.
  #
  # It is still only as fresh as the last DOWNLOAD, and cannot be otherwise:
  # zc_list_devices() returns identity and timestamps, not battery, so the
  # figure arrives with the readings. A battery changed this morning still
  # reads low here until the next download, which is confusing enough to be
  # worth saying rather than leaving the reader to work out.
  low <- which(!is.na(act$battery) & act$battery < 25)
  for (i in low) {
    age <- as.numeric(difftime(now, act$battery_as_of[i], units = "days"))
    note <- paste0("battery ", act$battery[i], "%")
    if (!is.na(age) && age >= 1) note <- paste0(note, " as of ", format(round(age)), "d ago")
    add(active$station_id[i], active$device_serial[i],
        if (act$battery[i] < 15) "high" else "medium", note, "battery")
  }

  #### 4. Hydro logger memory ####
  #
  # A U20 stops when its memory is full and says nothing about it. Three
  # loggers have been observed stopping at 21,693 to 21,695 readings, so 21,600
  # is used - a warning that fires a few days early costs nothing, one that
  # fires late costs the data.
  #
  # Reported as a DEADLINE rather than a percentage. "88% full" needs arithmetic
  # before it can be acted on; "fills 2026-12-15, 48 days" is a date to plan a
  # trip around.
  #
  # Two loggers filled TWICE before this existed: 21352826 and 21652375 were
  # launched at 10 minutes while metadata declared 15, so they filled in 150
  # days rather than 225. Which is why the interval comes from the DATA where
  # there is any - the declared value is what someone meant to set, the
  # timestamps are what the logger did, and it is the logger that fills the
  # memory.
  HOBO_CAPACITY <- 21600
  WARN_WITHIN_DAYS <- 60

  is_hobo <- !grepl("^z6", active$device_serial)
  hobo <- active[is_hobo, , drop = FALSE]
  hobo_reach <- act$data_to[is_hobo]

  for (i in seq_len(nrow(hobo))) {
    sn <- hobo$device_serial[i]

    interval <- NA_real_
    basis <- "declared"
    held <- tryCatch(
      list_device_files("device_hobo", pattern = paste0("^", sn, "_")),
      error = function(e) character(0))

    if (length(held) > 0) {
      # The newest file by its DATA, not by file.mtime(). Modification time
      # says when a file was written, which is not when its readings were
      # taken - importing the 2021-2025 archive in October 2026 gave a Fish
      # Bay file from 2021 the newest mtime on disk, and the check then
      # reported that logger as running at ten minutes because that is what
      # it did five years ago.
      #
      # The span is in the name: {serial}_{start}_{end}_raw.rds
      ends <- suppressWarnings(as.Date(
        sub("^.*_([0-9]{8})_([0-9]{8})(_[0-9T]+)?_raw\\.rds$", "\\2",
            basename(held)), format = "%Y%m%d"))
      newest <- if (all(is.na(ends))) held[which.max(file.mtime(held))]
                else held[which.max(ends)]
      obs <- tryCatch({
        l <- hobo_to_long(readRDS(newest), sn)
        u <- sort(unique(l$datetime))
        if (length(u) > 2) {
          g <- as.numeric(diff(u), units = "mins"); g <- g[g > 0]
          if (length(g)) as.numeric(names(which.max(table(round(g, 3)))))
          else NA_real_
        } else NA_real_
      }, error = function(e) NA_real_)
      if (!is.na(obs) && obs > 0) { interval <- obs; basis <- "observed" }
    }

    if (is.na(interval)) interval <- hobo$interval_min[i]
    if (is.na(interval) || interval <= 0) next

    # Memory fills from the launch - the last offload, or for a logger nobody
    # has read yet, the deployment
    # The logger is relaunched when it is offloaded, so its memory fills from
    # the end of the last file it gave
    since <- hobo_reach[i]
    from_deploy <- is.na(since)
    if (from_deploy) since <- hobo$deploy_datetime[i]
    if (is.na(since)) next

    full_at <- as.POSIXct(since) + HOBO_CAPACITY * interval * 60
    days_left <- as.numeric(difftime(full_at, now, units = "days"))

    if (days_left > WARN_WITHIN_DAYS) next

    when <- format(full_at, "%d %b %Y")

    note <- if (days_left < 0) {
      paste0("FULL since ", when, " - ", round(-days_left),
             " days of readings already lost")
    } else {
      paste0("fills ", when, " - ", round(days_left), " days")
    }

    # The thing that caused two losses already: a logger running faster than
    # metadata says
    # The date is worked from what the last file ran at - the cautious
    # reading - but nothing says the logger still runs at it: it may have
    # been relaunched at the recorded interval since. So the note says which
    # the date assumes, and where that came from, and claims no more
    if (basis == "observed" && !is.na(hobo$interval_min[i]) &&
        abs(interval - hobo$interval_min[i]) > 0.001) {
      note <- paste0(note, ", if still at ", interval, " min as in its last file (",
                     hobo$interval_min[i], " recorded)")
    } else if (from_deploy) {
      note <- paste0(note, ", never offloaded",
                     if (basis == "declared") " and interval unverified" else "")
    }

    add(hobo$station_id[i], sn,
        if (days_left <= 14) "high" else "medium", note, "memory")
  }

  #### 5. Subscriptions ####
  #
  # Not checked. The expiry date was typed in by hand and went stale, and the
  # API's own subscription status has proved unreliable - devices reporting
  # daily have shown as inactive. ZentraCloud's account page is the record.

  #### 6. Zentra devices with no ports configured ####
  ports <- tryCatch(load_zentra_ports_data(), error = function(e) NULL)
  if (!is.null(ports)) {
    zentra <- active[grepl("^z6", active$device_serial), , drop = FALSE]
    for (sn in unique(zentra$device_serial)) {
      live <- ports[ports$sn == sn & is.na(ports$valid_to) &
                    !is.na(ports$sensor) & ports$sensor != "none", ]
      if (nrow(live) == 0) {
        row <- zentra[zentra$device_serial == sn, ][1, ]
        add(row$station_id, sn, "high", "no ports configured", "ports")
      }
    }
  }

  #### 6b. Known broken, waiting on a visit ####
  # Listed here and nowhere else: "not reporting" leaves defunct loggers out,
  # since their silence is already known. Without this they would show up
  # only as a stale review, which reads as paperwork rather than as a station
  # that needs somebody to drive to it.
  broken <- active[tolower(active$status) %in% "defunct", , drop = FALSE]
  for (i in seq_len(nrow(broken))) {
    since <- if (!is.na(broken$last_visit[i])) {
      paste0(" - last seen ", format(as.Date(broken$last_visit[i]), "%d %b %Y"))
    } else ""
    add(broken$station_id[i], broken$device_serial[i], "medium",
        paste0(tolower(broken$status[i]), since), "known broken")
  }

  #### 7. Metadata never reviewed, or reviewed long ago ####
  # Only working stations. A review asks whether the record matches what is
  # physically out there, and for a logger known to be dead the answer is "yes,
  # still dead" until somebody visits. Nagging about it would age indefinitely
  # while meaning nothing.
  active <- active[!tolower(active$status) %in% "defunct", , drop = FALSE]

  if ("last_reviewed_utc" %in% names(active)) {
    for (i in seq_len(nrow(active))) {
      v <- active$last_reviewed_utc[i]
      if (is.na(v) || !nzchar(trimws(as.character(v)))) {
        add(active$station_id[i], active$device_serial[i], "low",
            "metadata never reviewed - 'Review a station's record' in the metadata manager",
            "metadata review")
        next
      }
      days <- as.numeric(difftime(now, as.POSIXct(as.character(v), tz = "UTC"),
                                  units = "days"))
      if (days > REVIEW_DUE_DAYS) {
        add(active$station_id[i], active$device_serial[i], "low",
            paste0("metadata last reviewed ", round(days / 30.4), " months ago - ",
                   "'Review a station's record' in the metadata manager"),
            "metadata review")
      }
    }
  }

  #### 7b. Elevations from the global fallback ####
  # Every VI-FLO station is inside USGS coverage, so a ground elevation from
  # the coarse global model means USGS could not be reached when the station
  # was entered. Kept, labeled - and listed here until it is looked up again
  if ("elev_source" %in% names(active)) {
    coarse <- which(active$elev_source %in% "open_meteo")
    for (i in coarse) {
      add(active$station_id[i], active$device_serial[i], "low",
          "elevation from the coarse global model - 'Correct device details' looks it up again",
          "metadata review")
    }
  }

  #### 8. Surveys outstanding ####
  # Everything each station type needs and its current deployment lacks -
  # the sensor heights as well as a pair's fall and reach - worked out from
  # surveys.csv by survey_needs(). Asked of every current row, so a primary
  # marked defunct, still in its housing, is still found to survey against
  needs <- tryCatch(survey_needs(meta), error = function(e) {
    add("(all)", NA, "error", paste("surveys.csv could not be read:", conditionMessage(e)),
        "survey")
    NULL
  })
  if (!is.null(needs)) {
    needs <- needs[needs$unique_id %in% active$unique_id, , drop = FALSE]
    for (k in seq_len(nrow(needs))) {
      add(needs$station_id[k], active$device_serial[match(needs$unique_id[k], active$unique_id)],
          "low", needs$detail[k], "survey")
    }
  }

  # And a station surveyed, but over a year ago: a channel silts up and
  # scours, and a sensor's height above the bed and a reach's fall drift with
  # it - in a gut or a pond, not at a weather or soil station, whose sensor
  # heights stay put. The newest survey of its current deployments counts
  surveyed <- tryCatch(read_table("surveys", remember = FALSE), error = function(e) NULL)
  if (!is.null(surveyed) && nrow(surveyed) > 0) {
    water <- active$unique_id[tolower(active$station_type) %in% c("hydro", "pond")]
    current <- surveyed[surveyed$unique_id %in% water, , drop = FALSE]
    for (st in unique(current$station_id)) {
      last <- max(as.Date(current$measured_on[current$station_id == st]), na.rm = TRUE)
      if (is.finite(last) && as.numeric(Sys.Date() - last) > RESURVEY_DAYS) {
        uid <- current$unique_id[current$station_id == st][1]
        add(st, active$device_serial[match(uid, active$unique_id)], "low",
            paste0("last surveyed ", format(last, "%d %b %Y"), " - over a year ago; survey it again"),
            "survey")
      }
    }
  }

  #### 9. Validation ####
  # Every problem validate_metadata() finds, each with the rows it is about
  checked <- tryCatch(validate_metadata(verbose = FALSE), error = function(e) NULL)
  if (is.null(checked)) {
    add("(all)", NA, "error", "the metadata could not be validated", "validation")
  } else {
    for (nm in names(checked$violations)) {
      v <- checked$violations[[nm]]
      detail <- paste0(nm, " - ", v$description)
      if (is.data.frame(v$data) && nrow(v$data) > 0) {
        shown <- local({
          op <- options(width = 400); on.exit(options(op))
          utils::capture.output(print(utils::head(v$data, 5), row.names = FALSE))
        })
        detail <- paste0(detail, "\n", paste0("        ", shown, collapse = "\n"))
        if (nrow(v$data) > 5) detail <- paste0(detail, "\n        ... and ", nrow(v$data) - 5, " more")
      }
      add("", NA, "medium", detail, "validation")
    }
  }

  #### 9b. Offloads not yet finished ####
  # Data still on a logger, a shuttle, a phone or an unexported file is data
  # at risk. Listed here as well as when a session opens; one waiting only for
  # the cloud is cleared instead once its readings have arrived
  if (!is.null(devices)) try(clear_arrived_uploads(devices, verbose = FALSE), silent = TRUE)
  pend <- tryCatch(load_pending_ingest(), error = function(e) NULL)
  if (!is.null(pend) && nrow(pend) > 0) {
    for (k in seq_len(nrow(pend))) {
      label <- PENDING_STAGE_LABELS[pend$stage[k]]
      if (is.na(label)) label <- pend$stage[k]
      sn <- meta$device_serial[match(pend$unique_id[k], meta$unique_id)]
      age <- as.numeric(Sys.Date() - as.Date(pend$field_visit_date[k]))
      add(pend$station_id[k], if (is.na(sn)) NA_character_ else sn,
          if (!is.na(age) && age > 14) "medium" else "low",
          paste0("visited ", format(as.Date(pend$field_visit_date[k]), "%d %b"), " - ", label),
          "unfinished")
    }
  }

  #### 10. Product 2 ####
  # Only what is waiting on something. The weekly job rebuilds whatever is
  # stale on every run - new files, corrected metadata - and new code reaches
  # it only through a release, so none of that is anyone's to-do. What is
  # left: a release tagged since the last run, and anything the last run
  # should have rebuilt and did not. See p2_attention()
  p2 <- tryCatch(p2_attention(), error = function(e) NULL)
  if (!is.null(p2)) {
    for (k in seq_len(nrow(p2))) add(p2$station[k], p2$device[k], p2$severity[k], p2$issue[k], "product 2")
  }
  loose <- tryCatch(p2_unlisted_files(), error = function(e) character(0))
  for (f in loose) {
    parts <- strsplit(f, "/", fixed = TRUE)[[1]]
    add(parts[length(parts) - 2], sub("^.*_([0-9]{4})\\.csv\\.gz$", "\\1", f), "low",
        paste0("file on disk not in the manifest: ", basename(f)), "product 2")
  }

  #### 11. The offline snapshot ####
  # A month after the last, or as soon as a release is tagged after it
  due <- tryCatch(snapshot_due(), error = function(e) NULL)
  if (!is.null(due)) add("", NA, "medium", paste0("Offline snapshot - ", due), "snapshot")

  #### 12. The weekly job ####
  # Not while the job itself is running: its own run is not in the log yet
  if (!isTRUE(getOption("viflo.publish_products"))) {
    o <- tryCatch(weekly_job_outstanding(), error = function(e) NULL)
    if (isTRUE(o$outstanding)) {
      add("", NA, "high", paste0("Has not run this week",
                                 if (!is.na(o$last)) paste0(" - last ", format(o$last, "%a %d %b", tz = "America/St_Thomas")),
                                 ". run_weekly_job() for the ways to start it"), "weekly job")
    }
  }

  if (length(found) == 0) {
    return(data.frame(station = character(0), device = character(0),
                      severity = character(0), issue = character(0),
                      type = character(0), stringsAsFactors = FALSE))
  }

  out <- do.call(rbind, found)
  out$severity <- factor(out$severity, levels = c("high", "medium", "low", "error"))

  # Grouped by TYPE, not by severity. These are different kinds of work -
  # ordering batteries, planning a field trip to
  # offload a logger - and a single list sorted by urgency buries one kind
  # under another. Severity orders within each group.
  # Field first, desk after: the first need somebody to drive somewhere, the
  # rest are answered from here.
  out$type <- factor(out$type, levels = c(TODO_FIELD, TODO_DESK, "error"))

  out[order(out$type, out$severity, out$station), ]
}


# The to-do's sections, in the order they print: field work, then desk work
TODO_FIELD <- c("reporting", "faults", "battery", "memory", "survey", "known broken")
TODO_DESK  <- c("weekly job", "unfinished", "status", "subscription", "ports", "metadata review", "validation", "product 2",
                "not in metadata", "snapshot")


# A station's survey is to be repeated at least this often: channels change
RESURVEY_DAYS <- 365

# A station's record is to be looked over at the desk at least this often:
# twice as often as the field visits, which come twice a year
REVIEW_DUE_DAYS <- 91

# Degrees an ATMOS 41 may be off level - on either axis, or the combined
# angle a G2 reports - before the to-do says so. ZentraCloud flags well past 2
TILT_LIMIT_DEG <- 3

#' A logger's newest Product 1 file, as readings
#'
#' @param device_serial Character
#' @return Data frame from read_p1_long(), or NULL when it has none
newest_p1_readings <- function(device_serial) {
  files <- list_device_files("device_zentra")
  files <- files[startsWith(basename(files), paste0(device_serial, "_"))]
  if (length(files) == 0) return(NULL)
  read_p1_long(sort(files, decreasing = TRUE)[1], device_serial = device_serial)
}

#' The latest tilt in a set of Product 1 readings
#'
#' An ATMOS 41 reports its X and Y axis level; an ATMOS 41 G2 one combined
#' Tilt Angle. Whichever it reports.
#'
#' @param long Data frame from read_p1_long()
#' @return Named numeric - X, Y, Tilt - or NULL
tilt_from_readings <- function(long) {
  axes <- c(X = "X-axis Level", Y = "Y-axis Level", Tilt = "Tilt Angle")
  out <- c()
  for (a in names(axes)) {
    r <- long[long$measurement %in% axes[[a]] & !is.na(long$value), , drop = FALSE]
    if (nrow(r) > 0) out[a] <- r$value[which.max(as.numeric(r$datetime))]
  }
  if (length(out) == 0) NULL else out
}

#' METER's words for each error code, from zentraR's catalog
#'
#' @return Named character, code -> label; empty where it cannot be had
error_code_labels <- function() {
  cat_ <- tryCatch(zc_call("zc_error_codes"), error = function(e) NULL)
  if (is.null(cat_) || nrow(cat_) == 0) return(character(0))
  stats::setNames(as.character(cat_$error_label), as.character(cat_$error_code))
}

#' The sensors whose latest reading carries an error code
#'
#' Per port, the latest reading of each measurement; a port whose latest
#' readings carry a code is one line, naming the measurements and the fault.
#' A fault that has since cleared is not listed.
#'
#' @param long Data frame from read_p1_long()
#' @param labels Named character from error_code_labels()
#' @return Data frame: port, datetime, issue
sensor_faults <- function(long, labels = character(0)) {
  none <- data.frame(port = integer(0), datetime = as.POSIXct(character(0)), issue = character(0))
  if (!"error_code" %in% names(long)) return(none)
  key <- paste(long$port, long$measurement)
  latest <- long[order(key, -as.numeric(long$datetime)), , drop = FALSE]
  latest <- latest[!duplicated(paste(latest$port, latest$measurement)), , drop = FALSE]
  bad <- latest[!is.na(latest$error_code) & latest$error_code != 0, , drop = FALSE]
  if (nrow(bad) == 0) return(none)
  out <- lapply(split(bad, paste(bad$port, bad$error_code)), function(b) {
    code <- as.character(b$error_code[1])
    said <- if (code %in% names(labels)) labels[[code]] else "a fault"
    where <- if (is.na(b$port[1])) "the logger" else
      paste0("port ", b$port[1], if (!is.na(b$sensor[1])) paste0(" (", b$sensor[1], ")") else "")
    data.frame(port = b$port[1], datetime = max(b$datetime),
               issue = paste0(where, " - ", paste(unique(b$measurement), collapse = ", "), ": ",
                              said, " (code ", code, ")"),
               stringsAsFactors = FALSE)
  })
  do.call(rbind, out)
}


# Each section's heading, and what it says when it is clear - shared by the
# console and the weekly email, so the two never name a section differently
TODO_HEADINGS <- c(
  "reporting"       = "NOT REPORTING",
  "faults"          = "SENSOR FAULTS  (as of the last download)",
  "battery"         = "BATTERY  (as of the last download)",
  "memory"          = "HYDRO LOGGER MEMORY",
  "survey"          = "SURVEYS OUTSTANDING",
  "known broken"    = "KNOWN BROKEN - NEEDS A VISIT",
  "weekly job"      = "THE WEEKLY JOB",
  "unfinished"      = "UNFINISHED OFFLOADS",
  "status"          = "STATUS TO CHECK",
  "subscription"    = "SUBSCRIPTIONS",
  "ports"           = "PORTS NOT CONFIGURED",
  "metadata review" = "METADATA REVIEW",
  "validation"      = "VALIDATION",
  "product 2"       = "PRODUCT 2",
  "not in metadata" = "NOT IN METADATA",
  "snapshot"        = "OFFLINE SNAPSHOT")

# Every section prints, empty or not. A heading that disappears when there is
# nothing under it leaves the reader to notice an absence, which nobody does;
# a heading saying "nothing here" is read in a second and believed.
TODO_CLEAR <- c(
  "reporting"       = "all reporting devices have been heard from",
  "faults"          = "no sensor reporting a fault in its latest reading",
  "battery"         = "no low batteries",
  "memory"          = "no logger fills within 60 days",
  "survey"          = "nothing waiting to be surveyed",
  "known broken"    = "nothing known broken in the field",
  "weekly job"      = "it has run this week",
  "unfinished"      = "no offload waiting to be finished",
  "status"          = "no status or setting to check",
  "subscription"    = "no subscription lapses within 30 days",
  "ports"           = "every device has its ports configured",
  "metadata review" = "every record reviewed recently",
  "validation"      = "metadata valid",
  "product 2"       = "nothing waiting, and every file in the manifest",
  "not in metadata" = "every logger has a metadata row",
  "snapshot"        = "one made within the month, at the newest release")


#' How a to-do row names its device
#'
#' @param rows Rows of get_network_todo() output
#' @param i Integer. Which row
#' @param meta Device metadata
#' @return Character
todo_device_label <- function(rows, i, meta) {
  ty <- as.character(rows$type[i])
  if (ty %in% c("product 2", "not in metadata")) return(rows$device[i])
  if (is.na(rows$device[i])) return("")
  device_display_name(rows$device[i], meta, station = rows$station[i])
}


#' Loggers recorded in known_unattributed.csv as wholly unattributed
#'
#' A row with no port and no dates covers the whole logger: one VI-FLO knows
#' about and deliberately attributes to nothing - retired and dropped from
#' ZentraCloud, or not VI-FLO's at all - so the to-do stops asking about it.
#'
#' @return Character serials
known_unattributed_loggers <- function() {
  k <- tryCatch(load_known_unattributed(), error = function(e) NULL)
  if (is.null(k) || nrow(k) == 0) return(character(0))
  whole <- is.na(k$port) & is.na(k$from) & is.na(k$to)
  unique(k$device_serial[whole & !is.na(k$device_serial)])
}


#' Renders the to-do list
#'
#' @param station Character. Stations, sites, a site's letters ("sr"),
#'   types or islands - see match_stations() - or NULL for the whole list
#' @param status Data frame from get_network_todo(); gathered when NULL. Given
#'   first, it is taken as the list, as the job gives it
#' @param quiet_if_clean Logical. Say nothing when there is nothing to say
#' @return Invisible TRUE
print_network_todo <- function(station = NULL, quiet_if_clean = FALSE, status = NULL) {

  # A to-do list given first, as the job and older calls give it
  if (is.data.frame(station)) { status <- station; station <- NULL }
  if (is.null(status)) status <- get_network_todo()
  if (!is.null(station)) status <- status[!is.na(status$station) & status$station %in% match_stations(station), , drop = FALSE]
  meta <- tryCatch(load_zentra_metadata(), error = function(e) NULL)

  headings <- TODO_HEADINGS
  clear <- TODO_CLEAR

  if (nrow(status) == 0 && quiet_if_clean) return(invisible(TRUE))

  errs <- status[status$type == "error", , drop = FALSE]
  work <- status[status$type != "error", , drop = FALSE]
  n <- nrow(work)
  cat("\n============================================\n")
  if (n == 0) {
    cat("  To-do - nothing needs attention\n")
  } else {
    cat("  To-do - ", n, " thing(s) worth a look\n", sep = "")
  }
  cat("============================================\n")

  box <- function(title) {
    cat("\n+------------------------------------------+\n")
    cat("|  ", format(title, width = 40), "|\n", sep = "")
    cat("+------------------------------------------+\n")
  }

  for (half in list(list("FIELD", TODO_FIELD), list("DESK", TODO_DESK))) {
    box(half[[1]])
    for (ty in half[[2]]) {
      rows <- work[work$type == ty, , drop = FALSE]
      cat("\n", headings[[ty]], "\n", sep = "")
      if (nrow(rows) == 0) {
        cat("   \u2713 ", clear[[ty]], "\n", sep = "")
        next
      }
      for (i in seq_len(nrow(rows))) {
        mark <- switch(as.character(rows$severity[i]),
                       high = "!", medium = " ", low = " ", "?")
        if (ty %in% c("validation", "snapshot")) {
          # A check by name, its rows beneath
          cat(" ", mark, " ", rows$issue[i], "\n", sep = "")
          next
        }
        dev <- todo_device_label(rows, i, meta)
        if (nchar(dev) > 23) dev <- paste0(substr(dev, 1, 22), "\u2026")
        # A long issue wraps, each line under the issue's own column
        lines <- strwrap(rows$issue[i], width = max(30, getOption("width", 120) - 42))
        cat(" ", mark, " ", format(rows$station[i], width = 14),
            format(dev, width = 24), paste(lines, collapse = paste0("\n", strrep(" ", 41))),
            "\n", sep = "")
      }
    }
  }

  if (nrow(errs) > 0) {
    cat("\nCOULD NOT CHECK\n")
    for (i in seq_len(nrow(errs))) cat(" ! ", errs$issue[i], "\n", sep = "")
  }

  n_high <- sum(work$severity == "high", na.rm = TRUE)
  if (n_high > 0) cat("\n  ! marks the ", n_high, " most urgent\n", sep = "")

  cat("\n  print_network_status() for every station, not only these\n\n")

  invisible(TRUE)
}


################################################################################
#                            THE ROSTER                                        #
#                                                                              #
# Every station and how it is doing. No thresholds, no judgement - the facts   #
# you would want in front of you when deciding where to go.                    #
#                                                                              #
# print_network_todo() answers "what needs attention". This answers "what is   #
# out there", which is the question when planning rather than reacting.        #
################################################################################


#' Every active station, with its current state
#'
#' @param devices Optional data frame from zc_list_devices(), to save a call
#' @return Data frame: watershed, station_id, device_serial, device_name,
#'   station_type, status, battery, last_contact, data_to, last_visit, reports
get_station_roster <- function(devices = NULL) {

  meta <- load_zentra_metadata()
  active <- meta[!tolower(meta$status) %in% TERMINAL_STATUSES, , drop = FALSE]
  if (nrow(active) == 0) return(active)
  act <- deployment_activity(active)

  # Asked of the API rather than of metadata, which is only as current as the
  # last thing that wrote it
  reached <- TRUE
  if (is.null(devices)) {
    devices <- tryCatch(zc_call("zc_list_devices", expand = "max_min_timestamp"),
                        error = function(e) { reached <<- FALSE; NULL })
  }

  last_contact <- as.POSIXct(rep(NA, nrow(active)), tz = "UTC")
  if (!is.null(devices) && nrow(devices) > 0) {
    hit <- match(active$device_serial, devices$device_id)
    last_contact <- devices$last_measurement[hit]
  }

  # How far the archive reaches for each deployment - from the download log,
  # through the files of its own logger during its own deployment
  data_to <- act$data_to

  out <- data.frame(
    watershed    = active$watershed,
    station_id   = active$station_id,
    device_serial= active$device_serial,
    device_name  = active$device_name,
    station_type = active$station_type,
    status       = active$status,
    battery      = act$battery,
    last_contact = last_contact,
    data_to      = data_to,
    last_visit   = active$last_visit,
    # A device that reaches the cloud, against one read by hand in the field.
    # They fail differently and are worth telling apart at a glance.
    reports      = tolower(active$status) %in% "online",
    stringsAsFactors = FALSE)

  # Carried on the result so the printer can distinguish "no contact recorded"
  # from "we could not ask". Blank cells look the same either way.
  attr(out, "api_reached") <- reached

  out[order(out$watershed, out$station_id), ]
}


#' Renders the roster
#'
#' @param roster Data frame from get_station_roster()
#' @return Invisible TRUE
print_station_roster <- function(roster = NULL) {

  if (is.null(roster)) roster <- get_station_roster()

  if (nrow(roster) == 0) {
    cat("\n  No active stations.\n\n")
    return(invisible(TRUE))
  }

  now <- Sys.time()
  ago <- function(x) {
    if (is.na(x)) return("-")
    h <- as.numeric(difftime(now, x, units = "hours"))
    if (h < 1)   return("just now")
    if (h < 48)  return(paste0(round(h), "h"))
    paste0(round(h / 24), "d")
  }

  cat("\n============================================\n")
  cat("  Network - ", nrow(roster), " active station(s)\n", sep = "")
  cat("============================================\n")

  # Device by name, as a person knows it; the serial only where it has none.
  # The cloud's newest reading and the archive's sit either side of the
  # battery, so the two dates are never read as one
  cat("\n  ", format("station", width = 14), format("device", width = 20),
      format("status", width = 9), format("cloud contact", width = 15),
      format("batt", width = 6), "archived to\n", sep = "")

  ws <- NULL
  for (i in seq_len(nrow(roster))) {
    if (!identical(roster$watershed[i], ws)) {
      ws <- roster$watershed[i]
      cat("\n  === ", ws, " ", strrep("=", max(0, 30 - nchar(ws))), "\n", sep = "")
    }

    batt <- if (is.na(roster$battery[i])) "-" else paste0(roster$battery[i], "%")

    # A manual device never reaches the cloud, so a contact time would be
    # meaningless rather than missing
    contact <- if (!roster$reports[i]) "offload" else ago(roster$last_contact[i])

    name <- roster$device_name[i]
    if (is.na(name) || !nzchar(trimws(name))) name <- roster$device_serial[i]
    if (nchar(name) > 19) name <- paste0(substr(name, 1, 18), "\u2026")

    cat("  ", format(roster$station_id[i], width = 14),
        format(name, width = 20),
        format(roster$status[i], width = 9),
        format(contact, width = 15),
        format(batt, width = 6),
        if (is.na(roster$data_to[i])) "-"
        else format(as.Date(roster$data_to[i]), "%Y-%m-%d"),
        "\n", sep = "")
  }

  if (identical(attr(roster, "api_reached"), FALSE)) {
    cat("\n  ! ZentraCloud could not be reached, so every cloud contact above is\n")
    cat("    unknown rather than absent. Check the API key.\n")
  }

  cat("\n  cloud contact is the newest reading ZentraCloud holds; archived to is\n")
  cat("  the newest reading downloaded into the archive\n")
  cat("\n  print_network_todo() for what needs attention\n\n")

  invisible(TRUE)
}


#' The roster, under its plainer name
#'
#' @param station Character. Stations, sites, a site's letters ("sr"),
#'   types or islands - see match_stations() - or NULL for every station
#' @param ... Passed to print_station_roster()
#' @return Invisible TRUE
print_network_status <- function(station = NULL, ...) {
  if (is.data.frame(station)) return(print_station_roster(station, ...))
  roster <- get_station_roster()
  if (!is.null(station)) roster <- roster[roster$station_id %in% match_stations(station), , drop = FALSE]
  print_station_roster(roster, ...)
}


#' What in Product 2 is waiting on something
#'
#' Since the weekly job runs from a release (v2.10), a station-year being
#' stale is usually just the job's next piece of work: a file downloaded or
#' ingested since the last run, metadata corrected since then, or code on main
#' that reaches the job only when a release is tagged. Two things are not:
#'
#'   - a release tagged since the last successful run. The next run rebuilds
#'     what it changes; until then the products are from the release before
#'   - a station-year that was already stale when the last run started, and
#'     still is. The run's Product 2 step should have rebuilt it, and did not -
#'     an error, a skip - and nothing else will say so
#'
#' "Already stale" is judged from when its cause arrived: a new Product 1
#' file by its download log time; changed metadata or ports by when the file
#' was last written. A change saved since the run is the next run's work,
#' never an alarm. Stale only because the code changed is never listed.
#'
#' @param stale Data frame from p2_stale(), or NULL to work it out
#' @param run One row from last_ok_run(), or NULL to read
#' @param release List from local_newest_release(), or NULL to read
#' @return Data frame: station, device, severity, issue
p2_attention <- function(stale = NULL, run = last_ok_run(), release = local_newest_release()) {
  out <- list()
  add <- function(st, dev, sev, issue) out[[length(out) + 1]] <<- data.frame(
    station = st, device = dev, severity = sev, issue = issue, stringsAsFactors = FALSE)
  done <- function() {
    if (length(out) == 0) return(data.frame(station = character(0), device = character(0),
                                            severity = character(0), issue = character(0)))
    do.call(rbind, out)
  }
  started <- if (is.null(run)) NA else as.POSIXct(run$started_utc, tz = "UTC")

  if (!is.null(release) && !is.na(release$when) && (is.na(started) || release$when > started)) {
    add("(all)", release$tag, "low",
        paste0(release$tag, " tagged since the last weekly run - the next run rebuilds what it changes"))
  }
  if (is.na(started)) return(done())

  if (is.null(stale)) stale <- p2_stale()
  stale <- stale[!grepl("code changed", stale$reason), , drop = FALSE]
  if (nrow(stale) == 0) return(done())

  written <- function(name) {
    f <- tryCatch(table_path(name), error = function(e) NA_character_)
    if (is.na(f) || !file.exists(f)) return(as.POSIXct(NA))
    file.mtime(f)
  }
  meta_when  <- written("device_metadata")
  ports_when <- written("zentra_ports")
  before <- function(t) !is.na(t) && t < started

  log <- load_download_log()
  log_when <- stats::setNames(as.POSIXct(log$timestamp_utc, tz = "UTC"), basename(log$filepath))
  m <- read_manifest(2)
  windows <- NULL

  for (k in seq_len(nrow(stale))) {
    st <- stale$station_id[k]; yr <- stale$year[k]; why <- stale$reason[k]
    missed <- if (grepl("new Product 1 file", why)) {
      if (is.null(windows)) windows <- deployment_windows(load_zentra_metadata())
      files <- basename(p1_files_for(st, yr, windows, names(log_when)))
      rows <- m[m$station_id == st & m$year == as.character(yr), , drop = FALSE]
      fresh <- setdiff(files, unlist(strsplit(rows$inputs, "; ", fixed = TRUE)))
      any(vapply(fresh, function(f) before(log_when[f]), logical(1)))
    } else if (grepl("ports changed", why)) {
      before(ports_when)
    } else {
      # Metadata changed, never built, no longer made, built before
      # fingerprints: all decided by the metadata
      before(meta_when) && before(ports_when)
    }
    if (isTRUE(missed)) {
      add(st, as.character(yr), "medium",
          paste0("still stale after the weekly run of ", format(started, "%d %b", tz = PROJECT_TZ),
                 " - ", why, ". The run should have rebuilt it - its Product 2 step may have failed"))
    }
  }
  done()
}

