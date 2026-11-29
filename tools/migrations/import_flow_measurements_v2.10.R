################################################################################
# import_flow_measurements_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop - 24 measurements, 11 sets filed
#
# Brings every flow measurement made before VI-FLO into its record,
# internal/discrete/hydro/flow_measurements.csv, from three sources:
#
#   1. The FlowTracker2 sets in the Raw-FlowTracker archive: each copied whole
#      into internal/discrete/hydro/flowtracker2/, named for its station and
#      the FlowTracker's own timestamp, with a row from its summary. Copies
#      of a set elsewhere in the archive, the same bytes, count once. A set
#      with no summary exported - River's of 12 November 2024 - is left out,
#      River having no station. lg1's of 12 November 2024, one station and no
#      discharge, an attempt abandoned, is filed with a row saying so.
#
#   2. measured_discharge.csv, the field log of 2022-2023: date, time and
#      discharge, written by hand, with no files. The meter is not recorded,
#      so the instrument is `unknown`.
#
#   3. qfits.csv, the prototype's rating-curve input: each measurement
#      paired with the prototype's level at its time. That level is kept
#      beside the measurement it belongs to, as prototype_stage_m, for
#      comparison. A qfits row matching no FlowTracker set and nothing in the
#      field log is added on its own: Jolly Hill's undated 0.0026 m3/s, known
#      only to fall between lg1's first deployment and the station's first
#      dated measurement. SR2's row at zero discharge is its gauge of zero
#      flow, already in surveys.csv as sr2's overflow, and is skipped.
#
#     SR1 -> sr1_hydro   SR2 -> sr2_hydro   JH, Jolly Hill -> lg1_hydro
#     Adv -> bta2_hydro  (a set of 1 May 2025, after bta2 went in)
#
# A field-log row and a qfits row are the same measurement when their site
# and discharge agree; a dated qfits row and a FlowTracker set, when the qfits
# time falls inside the set's start and end.
#
# Copies of the field log and qfits.csv go beside the record, unchanged, as
# prototype_measured_discharge.csv and prototype_qfits.csv - the raw record
# of the rows with no files of their own. The archive is only read.
#
# RUN ONCE, on either machine: the files reach the other through Box. Run
# again, it does nothing. A record already there that differs from what it
# would write stops it with nothing written.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/import_flow_measurements_v2.10.R"))
#   import_flow_measurements(ft_dir = choose.dir(), field_log = file.choose(),
#                            qfits = file.choose())                  # dry run
#   ... the same, with dry_run = FALSE
################################################################################

FLOW_STATIONS <- c(SR1 = "sr1_hydro", SR2 = "sr2_hydro", JH = "lg1_hydro",
                   `Jolly Hill` = "lg1_hydro", Adv = "bta2_hydro")
FLOW_RAW_LOG <- "prototype_measured_discharge.csv"
FLOW_RAW_QFITS <- "prototype_qfits.csv"

#' The FlowTracker2 sets in the archive, each once
#'
#' @param ft_dir Character
#' @return Data frame: dir, stem, site, station (NA where the site has none)
archive_flowtracker_sets <- function(ft_dir) {
  all <- list.files(ft_dir, pattern = "\\.ft(\\.[a-z]+)*$", recursive = TRUE, full.names = TRUE)
  stems <- unique(data.frame(dir = dirname(all), stem = sub("\\.ft(\\.[a-z]+)*$", "", basename(all)),
                             stringsAsFactors = FALSE))
  # A stem in two folders: the same set twice if its files match; keep one
  stems$sig <- vapply(seq_len(nrow(stems)), function(k) {
    f <- list.files(stems$dir[k], full.names = TRUE)
    f <- f[startsWith(basename(f), paste0(stems$stem[k], ".ft"))]
    paste(sort(paste(basename(f), unname(tools::md5sum(f)))), collapse = "|")
  }, character(1))
  dup <- duplicated(stems[, c("stem", "sig")])
  clash <- stems$stem[!dup][duplicated(stems$stem[!dup])]
  if (length(clash) > 0) stop("Two different sets named ", clash[1], " - nothing written", call. = FALSE)
  stems <- stems[!dup, c("dir", "stem")]
  stems$site <- sub("_[0-9]{8}-[0-9]{6}$", "", stems$stem)
  stems$station <- unname(FLOW_STATIONS[stems$site])
  stems[order(stems$station, stems$stem), ]
}

#' Every row the archive gives, and the sets to file
#'
#' @return List: rows (FLOW_COLUMNS), sets (data frame: dir, stem, new_stem),
#'   left_out (character), skipped (character)
plan_flow_measurements <- function(ft_dir, field_log, qfits, metadata) {
  sets <- archive_flowtracker_sets(ft_dir)
  left_out <- character(0)
  rows <- list(); filing <- list()
  for (k in seq_len(nrow(sets))) {
    st <- sets$station[k]
    dis <- file.path(sets$dir[k], paste0(sets$stem[k], ".ft.dis.csv"))
    if (is.na(st) || !file.exists(dis)) {
      left_out <- c(left_out, paste0(sets$stem[k], if (is.na(st)) " (no station)" else " (no summary exported)"))
      next
    }
    s <- read_flowtracker_summary(dis)
    if (is.character(s)) stop(sets$stem[k], ": ", s, call. = FALSE)
    new_stem <- flowtracker_filed_stem(st, sets$stem[k], s)
    rows[[length(rows) + 1]] <- flowtracker_row(s, st, new_stem)
    filing[[length(filing) + 1]] <- data.frame(dir = sets$dir[k], stem = sets$stem[k], new_stem = new_stem,
                                               stringsAsFactors = FALSE)
  }
  ft <- do.call(rbind, rows)

  # The field log
  log <- utils::read.csv(field_log, stringsAsFactors = FALSE)
  log_when <- as.POSIXct(paste(log$date, log$time), format = "%m/%d/%Y %H:%M", tz = PROJECT_TZ)
  if (any(is.na(log_when))) stop("A field-log row with an unreadable date or time", call. = FALSE)
  log_rows <- do.call(rbind, lapply(seq_len(nrow(log)), function(i) {
    flow_row(FLOW_STATIONS[[log$site[i]]], log_when[i], NA, "logged", log$q[i], source = FLOW_RAW_LOG)
  }))

  # qfits: each row to the measurement it describes, or a row of its own
  q <- utils::read.csv(qfits, stringsAsFactors = FALSE)
  q <- q[!is.na(q$q), ]
  skipped <- character(0)
  extra <- list()
  q_when <- as.POSIXct(q$date, tz = PROJECT_TZ, tryFormats = c("%Y-%m-%d %H:%M:%OS", "%Y-%m-%d %H:%M"),
                       optional = TRUE)
  for (i in seq_len(nrow(q))) {
    st <- FLOW_STATIONS[[q$site[i]]]
    if (q$q[i] == 0) { skipped <- c(skipped, paste0(q$site[i], " at level ", q$level[i], ", zero discharge - the gauge of zero flow")); next }
    if (!is.na(q_when[i])) {
      hit <- which(ft$station_id == st & as.POSIXct(ft$start, tz = PROJECT_TZ) <= q_when[i] &
                     as.POSIXct(ft$end, tz = PROJECT_TZ) >= q_when[i])
      if (length(hit) == 1) { ft$prototype_stage_m[hit] <- q$level[i]; next }
    }
    hit <- which(log_rows$station_id == st & abs(log_rows$discharge_m3s - q$q[i]) < 1e-9)
    if (length(hit) == 1) { log_rows$prototype_stage_m[hit] <- q$level[i]; next }
    extra[[length(extra) + 1]] <- i
  }
  extra_rows <- do.call(rbind, lapply(extra, function(i) {
    st <- FLOW_STATIONS[[q$site[i]]]
    if (!is.na(q_when[i])) {
      return(flow_row(st, q_when[i], NA, "logged", q$q[i], source = FLOW_RAW_QFITS, stage = q$level[i]))
    }
    # Undated: after the station's first deployment, before its first dated measurement
    first_in <- suppressWarnings(min(metadata$deploy_datetime[metadata$station_id == st], na.rm = TRUE))
    dated <- c(as.POSIXct(ft$start[ft$station_id == st], tz = PROJECT_TZ),
               log_when[vapply(log$site, function(x) FLOW_STATIONS[[x]], "") == st],
               q_when[vapply(q$site, function(x) FLOW_STATIONS[[x]], "") == st & !is.na(q_when)])
    first_dated <- if (length(dated) > 0) min(dated, na.rm = TRUE) else NA
    flow_row(st, if (is.finite(first_in)) format(as.Date(first_in, tz = PROJECT_TZ)) else NA,
             if (!is.na(first_dated)) format(as.Date(first_dated, tz = PROJECT_TZ)) else NA,
             "within", q$q[i], source = FLOW_RAW_QFITS, stage = q$level[i],
             notes = "undated; between the station's first deployment and its first dated measurement")
  }))

  all <- rbind(ft, log_rows, extra_rows)
  all <- all[order(all$station_id, all$start), ]
  rownames(all) <- NULL
  list(rows = all, sets = do.call(rbind, filing), left_out = left_out, skipped = skipped)
}

import_flow_measurements <- function(ft_dir, field_log, qfits, dry_run = TRUE) {
  if (!nzchar(Sys.getenv("VI_FLO_DATA_ROOT"))) {
    stop("VI_FLO_DATA_ROOT is not set - run start.R first.", call. = FALSE)
  }
  if (missing(ft_dir) || is.na(ft_dir) || !dir.exists(ft_dir)) stop("Give the Raw-FlowTracker folder", call. = FALSE)
  if (missing(field_log) || !file.exists(field_log)) stop("Give the path to measured_discharge.csv", call. = FALSE)
  if (missing(qfits) || !file.exists(qfits)) stop("Give the path to qfits.csv", call. = FALSE)
  if (!all(c("site", "date", "time", "q") %in% names(utils::read.csv(field_log, nrows = 1)))) {
    stop("Not measured_discharge.csv - expected site, date, time, q", call. = FALSE)
  }
  if (!all(c("site", "level", "q", "date") %in% names(utils::read.csv(qfits, nrows = 1)))) {
    stop("Not qfits.csv - expected site, level, q, date", call. = FALSE)
  }

  p <- plan_flow_measurements(ft_dir, field_log, qfits, load_zentra_metadata())
  problems <- flow_problems(p$rows)
  if (length(problems) > 0) stop(paste(problems, collapse = "; "), " - nothing written", call. = FALSE)
  dest <- flowtracker_dir(create = FALSE)
  hydro <- dirname(flow_measurements_path())

  cat("\nFlow measurements -> ", flow_measurements_path(), if (dry_run) "  (dry run)", "\n\n", sep = "")
  show <- p$rows
  for (k in seq_len(nrow(show))) {
    r <- show[k, ]
    when <- if (r$time_is == "within") paste0("between ", substr(r$start, 1, 10), " and ", substr(r$end, 1, 10))
            else substr(r$start, 1, 16)
    q <- if (is.na(r$discharge_m3s)) "no discharge" else sprintf("%.4f m3/s", r$discharge_m3s)
    stage <- if (is.na(r$prototype_stage_m)) "" else sprintf("   stage %.3f", r$prototype_stage_m)
    cat(sprintf("  %-11s %-29s %-14s %-13s %s%s\n", r$station_id, when, q, r$instrument,
                if (r$instrument == "flowtracker2") r$source else r$source, stage))
  }
  if (length(p$left_out) > 0) cat("\n  Left out: ", paste(p$left_out, collapse = ", "), "\n", sep = "")
  if (length(p$skipped) > 0) cat("  Skipped: ", paste(p$skipped, collapse = "; "), "\n", sep = "")

  path <- flow_measurements_path()
  if (file.exists(path)) {
    had <- read_flow_measurements()
    same <- nrow(had) == nrow(p$rows) && all(sort(had$source) == sort(p$rows$source)) &&
      isTRUE(all.equal(sort(had$discharge_m3s, na.last = TRUE), sort(p$rows$discharge_m3s, na.last = TRUE)))
    if (same) {
      cat("\n  Already in the record - nothing to do.\n\n")
      return(invisible(TRUE))
    }
    cat("\n  Stopped - flow_measurements.csv already exists and differs. Nothing written.\n\n")
    return(invisible(FALSE))
  }
  cat("\n  ", nrow(p$rows), " measurement(s): ", nrow(p$sets), " FlowTracker2 set(s) to file, ",
      sum(p$rows$instrument != "flowtracker2"), " from the field log and qfits\n", sep = "")
  if (dry_run) {
    cat("\nDry run - nothing written. Add dry_run = FALSE to write them.\n\n")
    return(invisible(TRUE))
  }

  dir.create(dest, recursive = TRUE, showWarnings = FALSE)
  for (k in seq_len(nrow(p$sets))) {
    if (all(file.exists(file.path(dest, paste0(p$sets$new_stem[k], ".ft.dis.csv"))))) next
    ok <- file_flowtracker_set(p$sets$dir[k], p$sets$stem[k], dest, p$sets$new_stem[k], move = FALSE)
    if (!isTRUE(ok)) stop(p$sets$stem[k], ": ", ok, call. = FALSE)
  }
  file.copy(field_log, file.path(hydro, FLOW_RAW_LOG), copy.date = TRUE)
  file.copy(qfits, file.path(hydro, FLOW_RAW_QFITS), copy.date = TRUE)
  ok <- add_flow_measurements(p$rows)
  if (!isTRUE(ok)) stop(ok, call. = FALSE)
  cat("\n  ✓ ", nrow(p$rows), " measurement(s) recorded, ", nrow(p$sets), " set(s) filed in flowtracker2/\n\n", sep = "")
  invisible(TRUE)
}
