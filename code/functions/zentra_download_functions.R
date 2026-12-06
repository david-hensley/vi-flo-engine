################################################################################
#                      ZENTRA API DOWNLOAD (v5)                                #
#                                                                              #
# Fetches readings from ZentraCloud through the v5 API and writes them as       #
# Product 1 - one file per download, keyed by DEVICE:                           #
#                                                                              #
#     internal/raw/device-data/zentra/                                          #
#         z6-12874_20260924_20260926_20260927T143022_raw.rds                    #
#                                                                              #
#     serial _ first record _ last record _ when fetched                        #
#                                                                              #
# Station attribution happens at Product 2. A station name in a Product 1       #
# filename would be an attribution, and attributions can be wrong.              #
#                                                                              #
#                                                                              #
# WHY FILE PER DOWNLOAD RATHER THAN ONE FILE PER DEVICE                         #
#                                                                              #
# zentraR's own store keeps one accumulating file per device, rewritten on      #
# every sync. That is simpler, but every rewrite is a new full copy in version  #
# control - roughly 47 GB of stored revisions after five years against 1.8 GB   #
# for files written once and never touched again.                              #
#                                                                              #
# Immutable files also mean a download can be audited: each file is exactly     #
# what one fetch returned, and download_log has one row pointing at it.         #
#                                                                              #
#                                                                              #
# WHERE EACH DEVICE RESUMES FROM                                                #
#                                                                              #
#   1. the latest timestamp in its existing Product 1 files                     #
#   2. failing that, the latest in the parsed backfill exports - this is what   #
#      the first run uses, and it is why the backfill and the API meet without  #
#      a gap or an overlap                                                      #
#   3. failing that, the device's first measurement, from the API               #
#                                                                              #
# Devices are discovered from the API, not from metadata. A logger reporting    #
# to ZentraCloud that VI-FLO does not yet know about still gets downloaded -    #
# an admin oversight should not become data loss. Attribution decides later     #
# what has a station.                                                           #
################################################################################


#' The one door to ZentraCloud
#'
#' Every call the engine makes to the API goes through here, so one switch can
#' close them all: the test suite sets options(viflo.offline = TRUE), and a test
#' can then never reach the real account, whatever key the machine holds. A
#' closed door is an error, which every caller already treats as "could not be
#' reached". A test forbids zentraR:: calls anywhere else.
#'
#' @param fn Character. The zentraR function, e.g. "zc_list_devices"
#' @param ... Its arguments
#' @return Whatever the zentraR function returns
zc_call <- function(fn, ...) {
  if (isTRUE(getOption("viflo.offline"))) {
    stop("ZentraCloud is off limits here (viflo.offline)", call. = FALSE)
  }
  getExportedValue("zentraR", fn)(...)
}

#' A request zentraR does not make, through the same door
#'
#' zentraR lists devices without their subscription or settings, so those come
#' from GET /v5/devices directly. Closed by viflo.offline like zc_call(), and
#' with the same key.
#'
#' @param path Character. After /v5/, e.g. "devices"
#' @param query Named list of query parameters
#' @return The parsed JSON, as lists
zc_api <- function(path, query = list()) {
  if (isTRUE(getOption("viflo.offline"))) {
    stop("ZentraCloud is off limits here (viflo.offline)", call. = FALSE)
  }
  token <- Sys.getenv("ZENTRACLOUD_V5_TOKEN")
  if (!nzchar(token)) stop("ZENTRACLOUD_V5_TOKEN is not set", call. = FALSE)
  url <- paste0("https://api.zentracloud.io/v5/", path,
                if (length(query)) paste0("?", paste(names(query), unlist(query), sep = "=", collapse = "&")))
  h <- curl::new_handle(timeout = 60)
  curl::handle_setheaders(h, "X-API-Key" = token, "Accept" = "application/json")
  r <- curl::curl_fetch_memory(url, handle = h)
  body <- rawToChar(r$content); Encoding(body) <- "UTF-8"
  if (r$status_code != 200) stop("ZentraCloud answered ", r$status_code, ": ", substr(body, 1, 120), call. = FALSE)
  jsonlite::fromJSON(body, simplifyVector = FALSE)
}


#' Every logger's subscription and settings, as ZentraCloud reports them
#'
#' @return Data frame from parse_device_details()
zc_device_details <- function() {
  found <- list(); page <- 1; pages <- 1
  while (page <= pages) {
    res <- zc_api("devices", list(expand = "subscription,settings,pending,connectivity,ports",
                                  limit = 100, page_num = page))
    pages <- if (is.null(res$pagination$total_pages)) 1 else res$pagination$total_pages
    found <- c(found, res$devices)
    page <- page + 1
  }
  parse_device_details(found)
}


#' Flattens GET /v5/devices entries into one row per logger
#'
#' @param devices List of device entries, as the API returns them
#' @return Data frame, with what each port reports as the attribute "ports"
#'   (device_serial, port, sensor, sensor_serial): device_serial, sub_status,
#'   paid_through (Date, local),
#'   auto_renew, interval_min, pending_interval, pending_other (the other
#'   settings waiting for the logger, comma-separated, "" for none),
#'   host_pending (a new server it has yet to move to, NA for none), blockers
#'   (what stops a change, comma-separated)
parse_device_details <- function(devices) {
  or <- function(x, y) if (is.null(x)) y else x
  rows <- lapply(devices, function(d) {
    sub <- or(d$subscription, list()); set <- or(d$settings, list())
    pend <- or(d$pending, list()); con <- or(d$connectivity, list())
    other <- setdiff(names(Filter(Negate(is.null), pend)), "logging_interval")
    data.frame(
      device_serial    = d$device_id,
      sub_status       = or(sub$status, NA_character_),
      paid_through     = if (is.null(sub$expiration_date)) as.Date(NA) else
        as.Date(as.POSIXct(sub$expiration_date, origin = "1970-01-01", tz = "UTC"), tz = PROJECT_TZ),
      auto_renew       = or(sub$auto_renew, NA),
      interval_min     = as.integer(or(set$logging_interval, NA)),
      pending_interval = as.integer(or(pend$logging_interval, NA)),
      pending_other    = paste(gsub("_", " ", other), collapse = ", "),
      host_pending     = or(con$pending_host_server, NA_character_),
      blockers         = paste(unlist(con$config_blockers), collapse = ", "),
      stringsAsFactors = FALSE)
  })
  out <- if (length(rows) == 0) parse_device_details(list(list(device_id = "x")))[0, ] else do.call(rbind, rows)
  # What each port reports having on it, sensor and serial - beside the
  # devices, one row per port
  ports <- do.call(rbind, c(list(data.frame(device_serial = character(0), port = integer(0),
                                            sensor = character(0), sensor_serial = character(0))),
    lapply(devices, function(d) {
      if (length(d$ports) == 0) return(NULL)
      do.call(rbind, lapply(d$ports, function(p) data.frame(
        device_serial = d$device_id, port = as.integer(or(p$port_num, NA)),
        sensor = or(p$sensor_short_name, NA_character_),
        sensor_serial = or(p$sensor_serial_number, NA_character_), stringsAsFactors = FALSE)))
    })))
  attr(out, "ports") <- ports
  out
}


#' Timestamp of the newest reading already held for a device
#'
#' @param device_sn Character
#' @return POSIXct, or NA if nothing is held
zentra_last_held <- function(device_sn) {

  #### Product 1 files ####
  p1 <- list_device_files("device_zentra")
  mine <- p1[startsWith(basename(p1), paste0(device_sn, "_"))]

  if (length(mine) > 0) {
    # Ordered by end date AND fetch stamp, then the last one read.
    #
    # End date alone is not enough: every file fetched on one day carries the
    # same end DATE, so ties were broken arbitrarily and a resume point could
    # come from a file fetched hours earlier - refetching readings already
    # held. The fetch stamp has seconds in it and never ties.
    parsed <- lapply(basename(mine), function(f) {
      parts <- strsplit(sub("_raw\\.rds$", "", f), "_")[[1]]
      stamp <- grep("^[0-9]{8}T[0-9]{6}$", parts, value = TRUE)
      list(end   = if (length(parts) >= 3) parts[3] else NA_character_,
           stamp = if (length(stamp) == 1) stamp else NA_character_)
    })

    ends   <- vapply(parsed, function(p) p$end,   character(1))
    stamps <- vapply(parsed, function(p) p$stamp, character(1))

    # Both sort correctly as text - zero-padded, fixed width
    ord <- order(ends, stamps, na.last = FALSE)
    newest <- mine[ord[length(ord)]]

    d <- readRDS(newest)
    # Two shapes live here. An API download names its time column `datetime`;
    # a parsed export names it `timestamp_utc`. Product 1 is a faithful
    # transcription of whatever the source gave, so the reader accommodates
    # both rather than the files being bent into one shape.
    tcol <- if ("datetime" %in% names(d)) "datetime" else
            if ("timestamp_utc" %in% names(d)) "timestamp_utc" else NA

    if (nrow(d) > 0 && !is.na(tcol)) return(max(d[[tcol]], na.rm = TRUE))
  }

  #### Parsed backfill exports ####
  bf <- file.path(wds("device_zentra_backfill"), "parsed",
                  paste0(device_sn, "_parsed.rds"))
  if (file.exists(bf)) {
    d <- readRDS(bf)
    if (nrow(d) > 0) return(max(d$timestamp_utc, na.rm = TRUE))
  }

  as.POSIXct(NA)
}


#' Downloads new readings for every device the key can reach
#'
#' @param devices Character vector of serials, or NULL for all
#' @param end POSIXct or date string. Latest reading to fetch, default now
#' @param max_active Integer. Retained for compatibility; fetching is now
#'   sequential, which costs little for the incremental windows this handles
#' @param dry_run Logical. Report the plan without fetching
#' @param key Character. API key, for a second ZentraCloud account
#' @return Invisible data frame, one row per device
zentra_download <- function(devices = NULL, end = NULL, max_active = 4L,
                            dry_run = FALSE, key = NULL) {

  if (!requireNamespace("zentraR", quietly = TRUE)) {
    stop("zentraR is not installed", call. = FALSE)
  }

  out_dir <- wds("device_zentra")
  if (!dir.exists(out_dir)) dir.create(out_dir, recursive = TRUE)

  # The run identifies itself before anything is attempted, so a run that
  # fails before fetching still has an id to log itself under. Same form as
  # the filename stamp and UTC for the same reason - a run can be triggered
  # from anywhere.
  run_started <- Sys.time()
  run_id <- format(run_started, "%Y%m%dT%H%M%S", tz = "UTC")

  cat("\n============================================\n")
  cat("  ZentraCloud download\n")
  if (dry_run) cat("  DRY RUN - nothing will be fetched\n")
  cat("============================================\n\n")

  #### Who exists ####
  known <- tryCatch(
    zc_call("zc_list_devices", expand = "max_min_timestamp", key = key),
    error = function(e) {
      cat("X Could not list devices: ", conditionMessage(e), "\n\n", sep = "")
      NULL
    })
  if (is.null(known)) {
    # Logged even though nothing was attempted. A run that cannot reach the
    # service is precisely the silence a run log exists to break.
    if (!dry_run) {
      zentra_log_run(run_id, run_started, Sys.time(),
                     seen = 0, fetched = 0, current = 0, errored = 0, rows = 0,
                     status = "failed",
                     message = "could not list devices")
    }
    return(invisible(NULL))
  }

  if (!is.null(devices)) known <- known[known$device_id %in% devices, ]

  # Loggers recorded as not to be archived - not VI-FLO's, on the account for
  # someone else's work - are left alone. Recorded in known_unattributed.csv,
  # whole-logger rows with archive FALSE; asked by name in the job's output
  stop_archiving <- tryCatch({
    k <- load_known_unattributed()
    k$device_serial[is.na(k$port) & is.na(k$from) & is.na(k$to) & k$archive %in% FALSE]
  }, error = function(e) character(0))
  if (length(stop_archiving) > 0 && any(known$device_id %in% stop_archiving)) {
    cat("Not archived, as recorded in known_unattributed.csv: ",
        paste(known$name[known$device_id %in% stop_archiving], collapse = ", "), "\n", sep = "")
    known <- known[!known$device_id %in% stop_archiving, ]
  }

  cat("Devices reachable: ", nrow(known), "\n\n", sep = "")

  #### Where each resumes ####
  plan <- data.frame(
    device_sn = known$device_id,
    name      = known$name,
    api_last  = known$last_measurement,
    stringsAsFactors = FALSE
  )
  plan$from <- as.POSIXct(vapply(plan$device_sn, function(s)
    as.numeric(zentra_last_held(s)), numeric(1)), origin = "1970-01-01", tz = "UTC")

  plan$source <- ifelse(is.na(plan$from), "first measurement", "existing data")
  plan$from[is.na(plan$from)] <-
    known$first_measurement[is.na(plan$from)]

  # Nothing newer than what we hold
  plan$skip <- !is.na(plan$api_last) & !is.na(plan$from) &
               plan$api_last <= plan$from

  for (i in seq_len(nrow(plan))) {
    cat("  ", format(plan$device_sn[i], width = 10),
        format(substr(plan$name[i], 1, 20), width = 21),
        if (plan$skip[i]) "up to date" else
          paste0("from ", format(plan$from[i], "%Y-%m-%d %H:%M"),
                 "  (", plan$source[i], ")"),
        "\n", sep = "")
  }

  todo <- plan[!plan$skip & !is.na(plan$from), ]
  cat("\nTo fetch: ", nrow(todo), " device(s)\n", sep = "")

  if (dry_run || nrow(todo) == 0) {
    if (nrow(todo) > 0) cat("\nRe-run with dry_run = FALSE to fetch.\n\n")
    else cat("\nEverything is up to date.\n\n")

    # A real run where everything was current is a correct outcome and logs as
    # ok. It is distinguishable from a run that fetched nothing because it
    # could not: devices_up_to_date carries the difference.
    if (!dry_run) {
      zentra_log_run(run_id, run_started, Sys.time(),
                     seen = nrow(plan), fetched = 0,
                     current = sum(plan$skip, na.rm = TRUE), errored = 0,
                     rows = 0, status = "ok")
    }
    return(invisible(plan))
  }

  #### Fetch ####
  cat("\n--------------------------------------------\n\n")

  # One stamp for the whole run: the file, its download_log row and the
  # run_log row all carry it, so "which run produced this file" and "what did
  # that run produce" are both answerable.
  fetched_at <- run_started
  stamp <- run_id
  results <- list()

  for (i in seq_len(nrow(todo))) {
    sn <- todo$device_sn[i]

    # A second past the last held reading, so nothing is fetched twice
    from <- todo$from[i] + 1

    # zc_get_readings rather than zc_sync. zc_sync returned nothing for
    # windows where zc_get_readings returned thousands of readings, and it did
    # so SILENTLY - reporting success while fetching nothing. For a job that
    # will run unattended that is disqualifying: the archive would go stale
    # and every run would claim to have worked.
    #
    # Dates are passed as plain "YYYY-MM-DD HH:MM:SS" strings. ZentraCloud
    # compares the timezones of start and end and rejects a mismatch with a
    # 422, so both are formatted the same way from UTC.
    from_str <- format(from, "%Y-%m-%d %H:%M:%S", tz = "UTC")
    end_str  <- format(if (is.null(end)) Sys.time() else as.POSIXct(end),
                       "%Y-%m-%d %H:%M:%S", tz = "UTC")

    data <- tryCatch(
      zc_call("zc_get_readings", device_id = sn, start = from_str, end = end_str,
                               key = key),
      error = function(e) {
        cat("  X ", sn, ": ", conditionMessage(e), "\n", sep = "")
        structure(list(), class = "zentra_fetch_error",
                  message = conditionMessage(e))
      })

    # An error and an empty result are different outcomes. Both fetch nothing,
    # but one means the device has nothing new and the other means we could not
    # ask - and a run log that conflates them would report a broken service as
    # a quiet week.
    if (inherits(data, "zentra_fetch_error")) {
      results[[length(results) + 1]] <- data.frame(
        device_sn = sn, rows = 0L, file = NA_character_,
        errored = TRUE,
        error = paste0(sn, ": ", attr(data, "message")),
        battery = NA_real_, last_reading = as.POSIXct(NA),
        stringsAsFactors = FALSE)
      next
    }

    if (is.null(data) || nrow(data) == 0) {
      cat("  - ", format(sn, width = 10), "nothing new\n", sep = "")
      results[[length(results) + 1]] <- data.frame(
        device_sn = sn, rows = 0L, file = NA_character_,
        errored = FALSE, error = NA_character_,
        battery = NA_real_, last_reading = as.POSIXct(NA),
        stringsAsFactors = FALSE)
      next
    }

    first <- min(data$datetime, na.rm = TRUE)
    last  <- max(data$datetime, na.rm = TRUE)

    # Span dates in PROJECT LOCAL, the fetch stamp in UTC - see the naming
    # rule in DATA_DICTIONARY.md. Without tz the span would follow whatever
    # zone the API returned, which need not be either.
    fname <- paste0(sn, "_",
                    format(first, "%Y%m%d", tz = PROJECT_TZ), "_",
                    format(last,  "%Y%m%d", tz = PROJECT_TZ), "_",
                    stamp, "_raw.rds")

    dev_dir <- device_data_dir(sn)
    if (!dir.exists(dev_dir)) dir.create(dev_dir, recursive = TRUE)
    saveRDS(data, file.path(dev_dir, fname))

    # Battery and the newest reading, from what was just fetched. Port 7 is the
    # logger's own battery; a fetch that carried none records none
    batt <- NA_real_
    if (all(c("port_num", "measurement") %in% names(data))) {
      b <- data[data$port_num %in% 7 & data$measurement == "Battery Percent", ]
      if (nrow(b) > 0) batt <- b$value[which.max(b$datetime)][1]
    }

    zentra_log_download(sn, first, last, nrow(data), fname, fetched_at, run_id,
                        battery = batt)

    cat("  + ", format(sn, width = 10),
        format(nrow(data), width = 8, big.mark = ","), " rows   ",
        format(first, "%Y-%m-%d"), " to ", format(last, "%Y-%m-%d"), "\n",
        sep = "")

    results[[length(results) + 1]] <- data.frame(
      device_sn = sn, rows = nrow(data), file = fname,
      errored = FALSE, error = NA_character_,
      battery = batt, last_reading = last,
      stringsAsFactors = FALSE)
  }

  res <- do.call(rbind, results)

  cat("\n--------------------------------------------\n")
  cat("Fetched ", format(sum(res$rows), big.mark = ","), " reading(s) across ",
      sum(res$rows > 0), " device(s)\n\n", sep = "")

  # The job writes the logs and nothing else. Battery and the newest reading
  # travel with each download's row in download_log.csv, where the network
  # status reads them; the device table is a person's to write

  n_errored <- sum(res$errored, na.rm = TRUE)
  status <- if (n_errored == 0) "ok" else "partial"

  if (n_errored > 0) {
    cat(n_errored, " device(s) errored - see run_log.csv\n\n", sep = "")
  }

  # Whether the metadata holds together, recorded with the run. It never
  # holds anything back - the archive is raw data, kept whatever the record
  # says - but a problem that appears between sessions shows up here first
  checked <- if (exists("validation_summary_line")) validation_summary_line() else ""
  if (nzchar(checked)) cat(checked, "\n\n", sep = "")

  zentra_log_run(run_id, run_started, Sys.time(),
                 seen = nrow(plan),
                 fetched = sum(res$rows > 0),
                 current = sum(plan$skip, na.rm = TRUE),
                 errored = n_errored,
                 rows = sum(res$rows),
                 status = status,
                 message = paste(c(checked, head(res$error[!is.na(res$error)], 2)),
                                 collapse = "; "))

  invisible(res)
}


#' Appends a Product 1 download to download_log.csv
#'
#' The row names the device, never a station: a Product 1 download is not
#' attributed to one, and guessing here would bake in exactly the kind of
#' assumption that Product 1 exists to avoid.
#'
#' @param device_sn,first,last,n,fname,fetched_at Download details
#' @return Invisible TRUE
zentra_log_download <- function(device_sn, first, last, n, fname, fetched_at,
                                run_id = NA_character_, battery = NA_real_) {

  rel <- path_relative_to(file.path(device_data_dir(device_sn), fname))

  # Two timezones, deliberately. A reading belongs to a place with a recorded
  # timezone, so start and end are project-local and match what the HOBO path
  # writes. A run timestamp belongs to a moment and could be triggered from
  # anywhere, so it is UTC - and the column is named for it.
  project_tz <- PROJECT_TZ

  entry <- data.frame(
    timestamp_utc = format(fetched_at, "%Y-%m-%d %H:%M:%S", tz = "UTC"),
    run_id        = run_id,
    device_serial = device_sn,
    start_date    = format(first, "%Y-%m-%d %H:%M:%S", tz = project_tz),
    end_date      = format(last,  "%Y-%m-%d %H:%M:%S", tz = project_tz),
    n_records     = n,
    filepath      = rel,
    download_type = "automatic",
    battery       = battery,
    stringsAsFactors = FALSE
  )

  # By column name, through the data layer. A file whose columns are not the
  # schema's is refused rather than reshaped: the schema changes only by a
  # migration, never by an append
  append_rows("download_log", entry)
}


#' Appends one row per invocation to run_log.csv
#'
#' download_log records what was FETCHED. A run that fetched nothing leaves no
#' row there at all - which is exactly the failure worth catching, since a job
#' that silently stops working looks identical to a quiet week.
#'
#' This records that the run happened, whatever it found. `devices_seen` is
#' worth as much as the rest: if it drops from 27 to 23 one week, something
#' changed in the account and nothing else would say so.
#'
#' @param run_id,started,finished Identify the run
#' @param seen,fetched,current,errored Device counts
#' @param rows Readings fetched
#' @param status "ok", "partial" or "failed"
#' @param message First error, or blank
#' @return Invisible TRUE
zentra_log_run <- function(run_id, started, finished, seen, fetched, current,
                           errored, rows, status, message = "") {


  entry <- data.frame(
    run_id             = run_id,
    started_utc        = format(started,  "%Y-%m-%d %H:%M:%S", tz = "UTC"),
    finished_utc       = format(finished, "%Y-%m-%d %H:%M:%S", tz = "UTC"),
    job                = "zentra_download",
    # Which computer ran it. One machine is meant to hold the scheduled job;
    # two hostnames alternating in this column is the quickest way to notice
    # that a task was installed somewhere and never removed.
    machine            = machine_name(),
    devices_seen       = seen,
    devices_fetched    = fetched,
    devices_up_to_date = current,
    devices_errored    = errored,
    rows_fetched       = rows,
    status             = status,
    message            = substr(message, 1, 300),
    stringsAsFactors   = FALSE
  )

  # By column name, through the data layer - see zentra_log_download()
  append_rows("run_log", entry)

  invisible(TRUE)
}



