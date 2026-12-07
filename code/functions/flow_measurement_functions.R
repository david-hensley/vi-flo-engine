################################################################################
# flow_measurement_functions.R - flow measurements
#
# A flow measurement is discharge measured by a person standing in the
# stream, at one moment - the counterpart of the discharge series an
# instrument records on a schedule. Data, not metadata, kept under
# internal/discrete/hydro/:
#
#     flowtracker2/             each FlowTracker2 measurement's files, whole
#     flow_measurements.csv     every flow measurement, whichever meter made it
#
# The raw files are grouped by the instrument that made them, as every
# discrete folder is; the record beside them spans instruments, so that what
# flow measurements exist has one answer. The earliest were made with
# another meter and written down by hand, with no files at all.
#
# A measurement's water level is not stored with it: it is read from the
# logger's own record at the measurement's time. Only where the time is not
# known is the prototype's level, `prototype_stage_m`, the only level there is.
################################################################################

# The record's columns, in order
FLOW_COLUMNS <- c(
  "station_id",
  "start",               # local time, YYYY-MM-DD HH:MM:SS
  "end",                 # local time; blank where only one time was written
  "time_is",             # FLOW_TIME_IS
  "discharge_m3s",
  "area_m2", "width_m", "mean_depth_m", "mean_velocity_ms",
  "uncertainty_iso_pct", "uncertainty_ive_pct",   # the FlowTracker's own two estimates
  "instrument",          # FLOW_INSTRUMENTS
  "source",              # the FlowTracker set's stem, or the file the row came from
  "prototype_stage_m",   # the prototype's level for it, from qfits.csv, for comparison
  "notes"
)

FLOW_TIME_IS <- c(
  "exact",    # start and end as the instrument recorded them
  "logged",   # one time, written in the field - in start
  "within"    # only a range is known: no earlier than start, no later than end
)

# The meters, and what each is called in the maintenance log
FLOW_INSTRUMENTS <- c(
  flowtracker2 = "FlowTracker2",                    # SonTek, from late 2023
  geopacks     = "GeoPacks Advanced Flowmeter",     # 2022, before the FlowTracker2
  unknown      = "a meter not recorded"
)

# The files a FlowTracker2 measurement leaves, after its stem
FLOWTRACKER_SUFFIXES <- c(".ft", ".ft.pdf", ".ft.ctl.csv", ".ft.dat.csv", ".ft.dis.csv", ".ft.sum.csv")


#### Where they live ####

#' The FlowTracker2 folder
flowtracker_dir <- function(create = TRUE) discrete_path("hydro", "flowtracker2", create = create)

#' The flow measurement record
flow_measurements_path <- function() file.path(wds("discrete"), "hydro", "flow_measurements.csv")


#### FlowTracker2 sets ####

#' The measurement sets in a folder
#'
#' A set is the files sharing one stem - the .ft file and what the desktop
#' software exported from it. A set already filed is named
#' <station_id>_<YYYYMMDD-HHMMSS>.
#'
#' @param dir Character
#' @return Data frame: stem, files (count), filed (logical), has_summary
flowtracker_sets <- function(dir = flowtracker_dir(create = FALSE)) {
  none <- data.frame(stem = character(0), files = integer(0), filed = logical(0),
                     has_summary = logical(0), stringsAsFactors = FALSE)
  if (!dir.exists(dir)) return(none)
  f <- list.files(dir)
  f <- f[grepl("\\.ft(\\.[a-z]+)*$", f)]
  if (length(f) == 0) return(none)
  stem <- sub("\\.ft(\\.[a-z]+)*$", "", f)
  out <- data.frame(stem = unique(stem), stringsAsFactors = FALSE)
  out$files <- as.integer(table(stem)[out$stem])
  out$filed <- grepl("^[a-z][a-z0-9]*_[a-z0-9]+_[0-9]{8}-[0-9]{6}$", out$stem)
  out$has_summary <- file.exists(file.path(dir, paste0(out$stem, ".ft.dis.csv")))
  out
}

#' A FlowTracker2 measurement's summary, from its .dis.csv
#'
#' @param path Character. The set's .ft.dis.csv
#' @return List: site, start, end (character, local), discharge, area, width,
#'   depth, velocity, iso, ive, stations, operator, failed (character: the
#'   quality checks that did not pass) - or a character message
read_flowtracker_summary <- function(path) {
  if (!file.exists(path)) return("No summary file (.ft.dis.csv) - export it from the FlowTracker2 software")
  x <- tryCatch(readLines(path, warn = FALSE, encoding = "UTF-8"), error = function(e) NULL)
  if (is.null(x)) return("Could not read the summary file")
  x <- sub("^﻿", "", gsub("\r", "", x))
  if (!any(grepl("^Total_Discharge,", x))) return("Not a FlowTracker2 summary - no Total_Discharge line")
  field <- function(key, section = NULL) {
    lines <- x
    if (!is.null(section)) {
      at <- match(section, x)
      if (is.na(at)) return(NA_character_)
      end <- which(x == "" & seq_along(x) > at)[1]
      lines <- x[(at + 1):(if (is.na(end)) length(x) else end - 1)]
    }
    l <- grep(paste0("^", key, ","), lines, value = TRUE)
    if (length(l) == 0) return(NA_character_)
    parts <- strsplit(l[1], ",", fixed = TRUE)[[1]]
    v <- if (length(parts) >= 3) trimws(parts[3]) else NA_character_
    if (is.na(v) || v %in% c("", "NaN")) NA_character_ else v
  }
  num <- function(v) suppressWarnings(as.numeric(v))
  qc_at <- match("Quality_Control_Checks", x)
  failed <- character(0)
  if (!is.na(qc_at)) {
    qc <- x[(qc_at + 1):length(x)]
    qc <- qc[grepl(",(Fail|Warning)\\s*$", qc)]
    failed <- sub(",.*$", "", qc)
  }
  list(site = field("Site_Name"), start = field("Local_Start_Time"), end = field("Local_End_Time"),
       discharge = num(field("Total_Discharge")), area = num(field("Total_Area")),
       width = num(field("Total_Width")), depth = num(field("Mean_Depth")),
       velocity = num(field("Mean_Velocity_Vx")),
       iso = num(field("Overall", "Discharge_Uncertainty_ISO")),
       ive = num(field("Overall", "Discharge_Uncertainty_IVE")),
       stations = suppressWarnings(as.integer(field("Number_Of_Stations"))),
       operator = field("Operator"), failed = failed)
}

#' The name a set is filed under
#'
#' The station, then the FlowTracker's own timestamp from the set's name - the
#' moment the measurement ended - or, failing that, the end time read from it.
#'
#' @param station_id Character
#' @param stem Character. The set's name as exported
#' @param summary List from read_flowtracker_summary()
#' @return Character
flowtracker_filed_stem <- function(station_id, stem, summary) {
  stamp <- if (grepl("_[0-9]{8}-[0-9]{6}$", stem)) sub("^.*_([0-9]{8}-[0-9]{6})$", "\\1", stem)
           else format(as.POSIXct(summary$end, tz = PROJECT_TZ), "%Y%m%d-%H%M%S")
  paste0(station_id, "_", stamp)
}

#' Copies a set's files under a new stem, each confirmed by checksum
#'
#' @param from_dir,stem Where the set is, and its name
#' @param to_dir,new_stem Where it goes, and its name there
#' @param move Logical. Delete the originals once copied
#' @return TRUE, or a character message (nothing left half-done)
file_flowtracker_set <- function(from_dir, stem, to_dir, new_stem, move = TRUE) {
  files <- list.files(from_dir)
  files <- files[startsWith(files, paste0(stem, ".ft"))]
  if (length(files) == 0) return(paste0("No files for ", stem))
  targets <- file.path(to_dir, paste0(new_stem, substring(files, nchar(stem) + 1)))
  if (any(file.exists(targets))) return(paste0(basename(targets[file.exists(targets)][1]), " already exists"))
  dir.create(to_dir, recursive = TRUE, showWarnings = FALSE)
  done <- character(0)
  for (k in seq_along(files)) {
    from <- file.path(from_dir, files[k])
    ok <- file.copy(from, targets[k], copy.date = TRUE) &&
      unname(tools::md5sum(from)) == unname(tools::md5sum(targets[k]))
    if (!ok) {
      unlink(c(done, targets[k]))
      return(paste0("Could not copy ", files[k]))
    }
    done <- c(done, targets[k])
  }
  if (move) unlink(file.path(from_dir, files))
  TRUE
}

#' A record row from a FlowTracker2 summary
#'
#' @param s List from read_flowtracker_summary()
#' @param station_id,source Character
#' @param notes Character
#' @return One-row data frame with FLOW_COLUMNS
flowtracker_row <- function(s, station_id, source, notes = NA_character_) {
  if (is.na(s$discharge) && is.na(notes)) {
    notes <- paste0("no discharge: ", s$stations, " station", if (isTRUE(s$stations == 1)) "" else "s",
                    if (length(s$failed) > 0) paste0("; failed ", paste(s$failed, collapse = ", ")) else "")
  }
  flow_row(station_id, s$start, s$end, "exact", s$discharge, area = s$area, width = s$width,
           depth = s$depth, velocity = s$velocity, iso = s$iso, ive = s$ive,
           instrument = "flowtracker2", source = source, notes = notes)
}

#' One record row
#'
#' @return One-row data frame with FLOW_COLUMNS
flow_row <- function(station_id, start, end, time_is, discharge, area = NA, width = NA, depth = NA,
                     velocity = NA, iso = NA, ive = NA, instrument = "unknown", source = NA,
                     stage = NA, notes = NA) {
  fmt <- function(t) {
    if (is.null(t) || length(t) == 0 || is.na(t) || !nzchar(as.character(t))) return(NA_character_)
    format(as.POSIXct(as.character(t), tz = PROJECT_TZ, tryFormats = c("%Y-%m-%d %H:%M:%OS", "%Y-%m-%d %H:%M", "%Y-%m-%d")),
           "%Y-%m-%d %H:%M:%S")
  }
  data.frame(station_id = station_id, start = fmt(start), end = fmt(end), time_is = time_is,
             discharge_m3s = as.numeric(discharge), area_m2 = as.numeric(area), width_m = as.numeric(width),
             mean_depth_m = as.numeric(depth), mean_velocity_ms = as.numeric(velocity),
             uncertainty_iso_pct = as.numeric(iso), uncertainty_ive_pct = as.numeric(ive),
             instrument = instrument, source = source, prototype_stage_m = as.numeric(stage),
             notes = as.character(notes), stringsAsFactors = FALSE)
}


#### The record ####

#' What is wrong with some record rows
#'
#' @param x Data frame with FLOW_COLUMNS
#' @return Character vector of problems, empty if none
flow_problems <- function(x) {
  missing <- setdiff(FLOW_COLUMNS, names(x))
  if (length(missing) > 0) return(paste0("missing column(s): ", paste(missing, collapse = ", ")))
  out <- character(0)
  if (any(is.na(x$station_id) | x$station_id == "")) out <- c(out, "a row with no station")
  bad <- unique(x$time_is[!x$time_is %in% FLOW_TIME_IS])
  if (length(bad) > 0) out <- c(out, paste0("unknown time_is: ", paste(bad, collapse = ", ")))
  bad <- unique(x$instrument[!x$instrument %in% names(FLOW_INSTRUMENTS)])
  if (length(bad) > 0) out <- c(out, paste0("unknown instrument: ", paste(bad, collapse = ", ")))
  if (any(x$time_is %in% c("exact", "logged") & is.na(x$start))) out <- c(out, "a measured time with no start")
  if (any(x$time_is == "within" & is.na(x$end))) out <- c(out, "a range with no end")
  if (any(!is.na(x$discharge_m3s) & x$discharge_m3s < 0)) out <- c(out, "a negative discharge")
  if (any(is.na(x$source) | x$source == "")) out <- c(out, "a row with no source")
  out
}

#' The flow measurement record
#'
#' @param station Character. Stations, sites, a site's letters ("sr"),
#'   types or islands - see match_stations() - or NULL for every station
#' @return Data frame with FLOW_COLUMNS; start and end as local POSIXct
read_flow_measurements <- function(station = NULL) {
  path <- flow_measurements_path()
  if (!file.exists(path)) {
    out <- flow_row("x", NA, NA, "exact", NA, source = "x")[0, ]
  } else {
    out <- utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character", na.strings = "")
    for (col in c("discharge_m3s", "area_m2", "width_m", "mean_depth_m", "mean_velocity_ms",
                  "uncertainty_iso_pct", "uncertainty_ive_pct", "prototype_stage_m")) {
      out[[col]] <- as.numeric(out[[col]])
    }
  }
  out$start <- as.POSIXct(out$start, tz = PROJECT_TZ)
  out$end <- as.POSIXct(out$end, tz = PROJECT_TZ)
  if (!is.null(station)) out <- out[out$station_id %in% match_stations(station), ]
  out
}

#' Adds rows to the record
#'
#' Checked first. A row for a source already in the record is refused: a
#' measurement is recorded once.
#'
#' @param rows Data frame with FLOW_COLUMNS
#' @return TRUE, or a character message
add_flow_measurements <- function(rows) {
  problems <- flow_problems(rows)
  if (length(problems) > 0) return(paste(problems, collapse = "; "))
  path <- flow_measurements_path()
  had <- if (file.exists(path)) {
    utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character", na.strings = "")
  } else NULL
  if (!is.null(had)) {
    key <- function(d) paste(d$station_id, d$source, d$start)
    dup <- key(rows) %in% key(had)
    if (any(dup)) return(paste0("Already recorded: ", rows$source[dup][1]))
  }
  rows <- rows[, FLOW_COLUMNS]
  for (col in names(rows)) rows[[col]] <- as.character(rows[[col]])
  all <- rbind(had, rows)
  all <- all[order(all$station_id, all$start), FLOW_COLUMNS]
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  tryCatch({
    utils::write.csv(all, path, row.names = FALSE, na = "")
    TRUE
  }, error = function(e) conditionMessage(e))
}
