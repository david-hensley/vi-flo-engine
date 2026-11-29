################################################################################
# repair_last_visits_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop - fb2_hydro's two loggers, 28 -> 30 October
#
# Until 29 November 2026, update_last_visit() set a station's last visit to
# whatever visit was logged most recently, not the latest one: a visit logged
# after a later one - a survey entered weeks afterwards, a maintenance entry
# caught up on - moved last_visit back. It now only moves forward; this
# repairs what it moved back before.
#
# For each deployment still in place, the latest visit is the latest entry in
# the maintenance log at its station, on or after the deployment began, that
# records a visit - every entry but those made from the desk: a status change,
# a metadata correction or deletion, a rename. Where that is later than the
# deployment's last_visit, last_visit is set to it. Only last_visit changes,
# and only ever forward.
#
# Retired deployments are left alone: their last_visit is the day they left,
# set by the workflow that retired them.
#
# RUN ONCE, on either machine: device_metadata.csv reaches the other through
# Box.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/repair_last_visits_v2.10.R"))
#   repair_last_visits()                  # dry run: lists every one behind
#   repair_last_visits(dry_run = FALSE)   # moves them forward
################################################################################

# Entries made from the desk, not on a visit
DESK_ACTIONS <- c("status_change", "metadata_correction", "metadata_deletion", "device_renamed")

#' Deployments whose last visit is behind the maintenance log
#'
#' @param metadata Data frame, the device table
#' @param log Data frame, the maintenance log
#' @return Data frame: row, unique_id, station_id, device_name, last_visit,
#'   latest (the latest visit the log has), action (that entry's action)
last_visits_behind <- function(metadata, log) {
  out <- data.frame(row = integer(0), unique_id = character(0), station_id = character(0),
                    device_name = character(0), last_visit = as.Date(character(0)),
                    latest = as.Date(character(0)), action = character(0), stringsAsFactors = FALSE)
  visits <- log[!log$action_type %in% DESK_ACTIONS & !is.na(log$field_visit_date), ]
  visits$day <- as.Date(visits$field_visit_date)
  active <- which(!tolower(metadata$status) %in% TERMINAL_STATUSES)
  for (i in active) {
    began <- as.Date(format(metadata$deploy_datetime[i], "%Y-%m-%d", tz = PROJECT_TZ))
    v <- visits[visits$station_id == metadata$station_id[i] & (is.na(began) | visits$day >= began), ]
    if (nrow(v) == 0) next
    latest <- max(v$day)
    had <- as.Date(metadata$last_visit[i])
    if (is.na(had) || latest > had) {
      out <- rbind(out, data.frame(row = i, unique_id = metadata$unique_id[i],
                                   station_id = metadata$station_id[i],
                                   device_name = metadata$device_name[i], last_visit = had,
                                   latest = latest, action = v$action_type[which.max(v$day)],
                                   stringsAsFactors = FALSE))
    }
  }
  out
}

repair_last_visits <- function(dry_run = TRUE) {
  metadata <- read_table("device_metadata", remember = FALSE)
  log <- read_table("maintenance_log", remember = FALSE)
  behind <- last_visits_behind(metadata, log)

  cat("\nLast visits behind the maintenance log", if (dry_run) "  (dry run)", "\n\n", sep = "")
  if (nrow(behind) == 0) {
    cat("  None - every deployment's last visit is its latest.\n\n")
    return(invisible(TRUE))
  }
  for (k in seq_len(nrow(behind))) {
    b <- behind[k, ]
    cat(sprintf("  %-12s %-22s %s -> %s   (%s)\n", b$station_id, b$device_name,
                if (is.na(b$last_visit)) "none      " else format(b$last_visit), format(b$latest), b$action))
  }
  if (dry_run) {
    cat("\n  ", nrow(behind), " to move forward\n\nDry run - nothing written. ",
        "repair_last_visits(dry_run = FALSE) to move them.\n\n", sep = "")
    return(invisible(TRUE))
  }
  metadata$last_visit[behind$row] <- behind$latest
  ok <- write_table("device_metadata", metadata, intent = "moving last visits forward to the latest logged")
  if (!isTRUE(ok)) {
    cat("\n  Not saved - see above.\n\n")
    return(invisible(FALSE))
  }
  left <- last_visits_behind(read_table("device_metadata", remember = FALSE), log)
  cat("\n  ✓ ", nrow(behind), " moved forward; ", nrow(left), " left behind\n\n", sep = "")
  invisible(nrow(left) == 0)
}
