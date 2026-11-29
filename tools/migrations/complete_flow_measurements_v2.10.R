################################################################################
# complete_flow_measurements_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop - 13 meters set, 19 entries logged
#
# Finishes the earlier flow measurements that import_flow_measurements_v2.10.R
# brought into flow_measurements.csv, in two parts:
#
# 1. Their meter. The measurements written down by hand, with no files, came
#    in as `unknown`. Those of 2022 were made with a GeoPacks Advanced
#    Flowmeter; from late 2023 on, with the FlowTracker2, its files not kept
#    (David, November 2026). So a row with no files of its own is `geopacks`
#    if it falls in 2022, and `flowtracker2` otherwise - Jolly Hill's undated
#    one included, which falls between August 2023 and February 2024. Its
#    notes say the files were not kept. Only `instrument` and `notes` change.
#
# 2. The maintenance log. Each measurement with a date gets a
#    flow_measurement entry on that day, as the workflow gives a new one,
#    unless the day already has one at that station - so a visit with two
#    measurements gets one entry naming both. Logged as DAH, against the
#    deployment in place that day; a day with none at the station is listed
#    and skipped. Last visits are not touched: these are all in the past.
#
# RUN ONCE, on either machine: both files reach the other through Box. Run
# again, it does nothing.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/complete_flow_measurements_v2.10.R"))
#   complete_flow_measurements()                 # dry run
#   complete_flow_measurements(dry_run = FALSE)
################################################################################

FLOW_NO_FILES_NOTE <- "written down at the time; files not kept"

#' The meter for each row with no files of its own
#'
#' @param x Data frame from read_flow_measurements()
#' @return Character, one per row - unchanged where the row has files
flow_meter_by_year <- function(x) {
  hand <- x$instrument == "unknown" & x$source %in% c("prototype_measured_discharge.csv", "prototype_qfits.csv")
  when <- ifelse(is.na(x$start), format(x$end, "%Y"), format(x$start, "%Y"))
  ifelse(hand, ifelse(when == "2022", "geopacks", "flowtracker2"), x$instrument)
}

complete_flow_measurements <- function(dry_run = TRUE) {
  path <- flow_measurements_path()
  if (!file.exists(path)) stop("No flow_measurements.csv - run import_flow_measurements_v2.10.R first", call. = FALSE)
  raw <- utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character", na.strings = "")
  x <- read_flow_measurements()
  metadata <- load_zentra_metadata()
  log <- read_table("maintenance_log", remember = FALSE)

  cat("\nCompleting the earlier flow measurements", if (dry_run) "  (dry run)", "\n\n", sep = "")

  #### 1. The meter ####
  meter <- flow_meter_by_year(x)
  change <- which(meter != x$instrument)
  cat("  Meter\n")
  if (length(change) == 0) cat("    every row has its meter - already done\n")
  for (k in change) {
    cat(sprintf("    %-11s %s  %-14s unknown -> %s\n", x$station_id[k],
                if (is.na(x$start[k])) paste0("by ", format(x$end[k], "%Y-%m-%d")) else format(x$start[k], "%Y-%m-%d"),
                sprintf("%.4f m3/s", x$discharge_m3s[k]), meter[k]))
  }

  #### 2. The maintenance log ####
  dated <- x[x$time_is %in% c("exact", "logged") & !is.na(x$start), ]
  dated$instrument <- meter[x$time_is %in% c("exact", "logged") & !is.na(x$start)]
  dated$day <- as.Date(format(dated$start, "%Y-%m-%d"))
  days <- unique(dated[, c("station_id", "day")])
  had <- log[log$action_type == "flow_measurement", ]
  entries <- list(); skipped <- character(0)
  for (k in seq_len(nrow(days))) {
    st <- days$station_id[k]; d <- days$day[k]
    if (any(had$station_id == st & as.Date(had$field_visit_date) == d)) next
    m <- dated[dated$station_id == st & dated$day == d, ]
    uid <- station_deployment_on(st, d, metadata)
    if (is.na(uid)) { skipped <- c(skipped, paste(st, format(d))); next }
    what <- paste0(ifelse(is.na(m$discharge_m3s), "no discharge", paste0(m$discharge_m3s, " m3/s")),
                   " by ", unname(FLOW_INSTRUMENTS[m$instrument]))
    entries[[length(entries) + 1]] <- list(
      station = st, day = d, uid = uid,
      details = paste0("Flow measurement", if (nrow(m) > 1) "s" else "", ": ", paste(what, collapse = "; "),
                       " (recorded from the earlier record, November 2026)"))
  }
  cat("\n  Maintenance log\n")
  if (length(entries) == 0) cat("    every dated measurement has its entry - already done\n")
  for (e in entries) cat(sprintf("    %s  %-11s %s\n", format(e$day), e$station, e$details))
  if (length(skipped) > 0) cat("    skipped, no logger at the station that day: ", paste(skipped, collapse = ", "), "\n", sep = "")

  if (dry_run) {
    cat("\n  ", length(change), " meter(s) to set, ", length(entries), " entr(ies) to log",
        "\n\nDry run - nothing written. complete_flow_measurements(dry_run = FALSE) to do it.\n\n", sep = "")
    return(invisible(TRUE))
  }

  if (length(change) > 0) {
    raw$instrument[change] <- meter[change]
    raw$notes[change] <- ifelse(is.na(raw$notes[change]), FLOW_NO_FILES_NOTE,
                                paste0(FLOW_NO_FILES_NOTE, "; ", raw$notes[change]))
    utils::write.csv(raw, path, row.names = FALSE, na = "")
  }
  for (e in entries) {
    r <- create_maintenance_entry(field_visit_date = e$day, station_id = e$station, unique_id = e$uid,
                                  action_type = "flow_measurement", details = e$details, logged_by = "DAH")
    if (!isTRUE(r)) stop(e$station, " ", format(e$day), ": ", r, call. = FALSE)
  }
  cat("\n  ✓ ", length(change), " meter(s) set, ", length(entries), " entr(ies) logged\n\n", sep = "")
  invisible(TRUE)
}
