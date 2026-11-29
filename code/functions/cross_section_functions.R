################################################################################
# cross_section_functions.R - channel cross sections
#
# A cross section is the shape of a channel across it, measured once and
# kept: the basis of a reach-averaged hydraulic radius where a station rests
# on Manning rather than on flow measurements. It belongs to the STATION, not
# to a logger - the channel stays when a logger is swapped - so it is data in
# internal/discrete/surveys/gut_surveys/cross_sections/, not metadata.
#
# Each survey there is two files: the instrument's export or the field
# record, as it came, and beside it a tidy CSV of what was drawn from it - one
# row per point. Each section is measured from its own thalweg, its lowest
# measured point, so no section needs tying to a sensor: the logger's height
# above the bed, in surveys.csv, says where the thalweg stands.
#
# Averaging the sections into one radius at a given level is Product 3's.
# Nothing here computes discharge.
################################################################################

# The tidy file's columns, in order
CROSS_SECTION_COLUMNS <- c(
  "station_id",   # the station, e.g. bta2_hydro
  "measured_on",  # the survey's date, YYYY-MM-DD
  "date_is",      # CROSS_SECTION_DATES: is measured_on the day, or a bound?
  "section",      # the section's name within the survey: 1, 2, 3 or upstream...
  "point",        # order across the section, left bank first
  "offset_m",     # across the channel from the instrument; left bank negative
  "height_m",     # above the section's thalweg, its lowest measured point
  "point_type",   # CROSS_SECTION_POINT_TYPES
  "method",       # CROSS_SECTION_METHODS
  "source",       # the file the point was read from
  "notes"
)

CROSS_SECTION_DATES <- c(
  "exact",        # measured that day
  "on_or_before"  # measured no later than that day - the day itself unknown
)

CROSS_SECTION_POINT_TYPES <- c(
  "measured",     # a point someone shot or read
  "extended"      # not measured: a bank carried up past the last shot, or a
                  # wall, to give a flood somewhere to go. Left out unless
                  # asked for
)

CROSS_SECTION_METHODS <- c(
  "level",        # rod readings through a level
  "laser",        # TruPulse or other rangefinder
  "tape"
)

# Banks are named looking downstream
CROSS_SECTION_LEFT <- "left bank negative, looking downstream"


#### Where they live ####

#' The cross sections' folder
#'
#' @param create Logical. Create it if missing
#' @return Character. Absolute path
cross_section_dir <- function(create = TRUE) get_gut_survey_dir("cross_sections", create = create)

#' The standard name for a survey's tidy file
#'
#' <station_id>_cross_sections_<instrument>_<YYYYMMDD>.csv, named for the
#' instrument as the other survey files are - `rod`, `trupulse` - while the
#' rows' `method` says how it was used. The raw file beside it keeps the same
#' stem with its own extension. A second survey with the same instrument on
#' the same day gets _2, _3.
#'
#' @param station_id Character
#' @param instrument Character, e.g. "rod", "trupulse"
#' @param measured_on Date or character
#' @param dir Character. Folder to check for collisions, NULL to skip
#' @return Character. Filename only
cross_section_filename <- function(station_id, instrument, measured_on, dir = NULL) {
  build_survey_filename(station_id, "cross_sections", instrument, measured_on, "csv", dir = dir)
}


#### Heights ####

#' Heights above each section's thalweg
#'
#' The thalweg is a section's lowest MEASURED point: an extended point can sit
#' anywhere and never sets the zero.
#'
#' @param height Numeric. Heights on any common datum within each section,
#'   larger is higher
#' @param section Character or integer. Which section each point is in
#' @param point_type Character. CROSS_SECTION_POINT_TYPES, or NULL for all measured
#' @return Numeric. Height above the section's thalweg
thalweg_heights <- function(height, section, point_type = NULL) {
  measured <- if (is.null(point_type)) rep(TRUE, length(height)) else point_type == "measured"
  floor <- tapply(ifelse(measured, height, Inf), section, min)
  height - as.vector(floor[as.character(section)])
}


#### Checking and writing ####

#' What is wrong with a set of cross-section rows
#'
#' One survey's rows: one station, one date, every section with at least
#' three measured points, numbered across from the left bank and lying in
#' that order, with its lowest measured point at zero.
#'
#' @param x Data frame with CROSS_SECTION_COLUMNS
#' @return Character vector of problems, empty if none
cross_section_problems <- function(x) {
  out <- character(0)
  missing <- setdiff(CROSS_SECTION_COLUMNS, names(x))
  if (length(missing) > 0) return(paste0("missing column(s): ", paste(missing, collapse = ", ")))
  if (nrow(x) == 0) return("no rows")

  if (length(unique(x$station_id)) != 1) out <- c(out, "more than one station")
  if (length(unique(as.character(x$measured_on))) != 1) out <- c(out, "more than one date")
  if (any(is.na(as.Date(x$measured_on)))) out <- c(out, "a missing or unreadable date")
  vocab <- list(date_is = CROSS_SECTION_DATES, point_type = CROSS_SECTION_POINT_TYPES,
                method = CROSS_SECTION_METHODS)
  for (col in names(vocab)) {
    bad <- unique(x[[col]][!x[[col]] %in% vocab[[col]]])
    if (length(bad) > 0) out <- c(out, paste0("unknown ", col, ": ", paste(bad, collapse = ", ")))
  }
  for (col in c("section", "point", "offset_m", "height_m")) {
    if (any(is.na(x[[col]]) | x[[col]] == "")) out <- c(out, paste0("a missing ", col))
  }
  if (length(out) > 0) return(out)

  for (s in unique(x$section)) {
    d <- x[x$section == s, ]
    d <- d[order(d$point), ]
    m <- d$point_type == "measured"
    if (sum(m) < 3) out <- c(out, paste0("section ", s, ": fewer than three measured points"))
    if (anyDuplicated(d$point)) out <- c(out, paste0("section ", s, ": a point number used twice"))
    if (is.unsorted(d$offset_m)) out <- c(out, paste0("section ", s, ": points not in order across"))
    if (any(m) && abs(min(d$height_m[m])) > 1e-6) {
      out <- c(out, paste0("section ", s, ": lowest measured point is not at zero"))
    }
  }
  out
}

#' Writes one survey's tidy file
#'
#' Checked first; never over an existing file.
#'
#' @param x Data frame with CROSS_SECTION_COLUMNS
#' @param path Character. Where to write it
#' @return TRUE, or a character message saying why not
write_cross_sections <- function(x, path) {
  problems <- cross_section_problems(x)
  if (length(problems) > 0) return(paste(problems, collapse = "; "))
  if (file.exists(path)) return(paste0(basename(path), " already exists"))
  x <- x[order(x$section, x$point), CROSS_SECTION_COLUMNS]
  x$measured_on <- format(as.Date(x$measured_on), "%Y-%m-%d")
  x$offset_m <- round(x$offset_m, 4)
  x$height_m <- round(x$height_m, 4)
  ok <- tryCatch({
    utils::write.csv(x, path, row.names = FALSE, na = "")
    TRUE
  }, error = function(e) conditionMessage(e))
  ok
}


#### Reading ####

#' The cross sections on file
#'
#' @param station Character vector, or NULL for every station
#' @param extended Logical. Include the points nobody measured
#' @param dir Character. The folder to read, by default cross_section_dir()
#' @return Data frame with CROSS_SECTION_COLUMNS and `survey`, the tidy
#'   file's name without its extension - one survey's sections share it
read_cross_sections <- function(station = NULL, extended = FALSE, dir = NULL) {
  if (is.null(dir)) dir <- cross_section_dir(create = FALSE)
  empty <- as.data.frame(setNames(replicate(length(CROSS_SECTION_COLUMNS) + 1, character(0),
                                            simplify = FALSE), c(CROSS_SECTION_COLUMNS, "survey")))
  files <- if (dir.exists(dir)) list.files(dir, pattern = "_cross_sections_.*\\.csv$", full.names = TRUE) else character(0)
  if (!is.null(station)) {
    files <- files[sub("_cross_sections_.*$", "", basename(files)) %in% station]
  }
  if (length(files) == 0) return(empty)

  out <- do.call(rbind, lapply(files, function(f) {
    d <- utils::read.csv(f, stringsAsFactors = FALSE, colClasses = "character")
    d$survey <- sub("\\.csv$", "", basename(f))
    d[, c(CROSS_SECTION_COLUMNS, "survey")]
  }))
  out$point <- as.integer(out$point)
  out$offset_m <- as.numeric(out$offset_m)
  out$height_m <- as.numeric(out$height_m)
  out$measured_on <- as.Date(out$measured_on)
  if (!extended) out <- out[out$point_type == "measured", ]
  out <- out[order(out$station_id, out$measured_on, out$survey, out$section, out$point), ]
  rownames(out) <- NULL
  out
}


#### Looking at them ####

#' One survey's sections, overlaid on their common thalweg
#'
#' Measured points as dots joined by a line; extended points, when present,
#' as red crosses joined by a dashed line, so nobody mistakes them for survey.
#'
#' @param x Data frame: one survey's rows from read_cross_sections()
#' @param position Character, e.g. "3 of 11", or NULL
#' @return Invisibly, the number of sections drawn
draw_cross_sections <- function(x, position = NULL) {
  cols <- c("#1b6ca8", "#c2571a", "#2f8a3c", "#7b4ea3", "#8c564b", "#d62728")
  sections <- unique(x$section)
  when <- sub("^0", "", format(x$measured_on[1], "%d %b %Y"))
  if (x$date_is[1] == "on_or_before") when <- paste("on or before", when)
  title <- paste0(x$station_id[1], "  -  ", x$method[1], ", ", when)
  if (!is.null(position)) title <- paste0(title, "   (", position, ")")

  # Headroom above the highest point, for the legend
  xr <- range(x$offset_m); yr <- range(c(0, x$height_m))
  yr[2] <- yr[2] + 0.12 * diff(yr)
  graphics::plot(NA, xlim = xr, ylim = yr, las = 1, main = title,
                 xlab = paste0("Distance across (m), ", CROSS_SECTION_LEFT),
                 ylab = "Height above the thalweg (m)")
  graphics::abline(h = 0, col = "grey85")
  graphics::abline(v = 0, col = "grey85", lty = 3)
  for (i in seq_along(sections)) {
    col <- cols[(i - 1) %% length(cols) + 1]
    d <- x[x$section == sections[i], ]
    d <- d[order(d$point), ]
    m <- d$point_type == "measured"
    # Solid between two measured points, dashed where either end is extended
    if (nrow(d) > 1) {
      a <- seq_len(nrow(d) - 1); b <- a + 1
      both <- m[a] & m[b]
      graphics::segments(d$offset_m[a], d$height_m[a], d$offset_m[b], d$height_m[b],
                         col = col, lwd = ifelse(both, 1.6, 1.3), lty = ifelse(both, 1, 2))
    }
    graphics::points(d$offset_m[m], d$height_m[m], col = col, pch = 19, cex = 0.7)
    if (any(!m)) graphics::points(d$offset_m[!m], d$height_m[!m], col = "red", pch = 4, cex = 1.2, lwd = 2)
  }
  labels <- paste("section", sections)
  if (any(x$point_type == "extended")) labels <- c(labels, "extended, not measured")
  graphics::legend("top", legend = labels, bty = "n", horiz = TRUE, cex = 0.85,
                   col = c(cols[(seq_along(sections) - 1) %% length(cols) + 1],
                           if (any(x$point_type == "extended")) "red"),
                   lwd = c(rep(2, length(sections)), if (any(x$point_type == "extended")) NA),
                   pch = c(rep(NA, length(sections)), if (any(x$point_type == "extended")) 4))
  invisible(length(sections))
}

#' Steps through the cross sections, one survey at a time
#'
#' Each plot is one survey: its sections overlaid on their common thalweg,
#' left bank on the left as seen looking downstream. Enter for the next, b for
#' back, e to show or hide the extended points, q to stop. Or write the lot to
#' one PDF.
#'
#' @param station Character vector, or NULL for every station
#' @param pdf Character. A file to write every plot to, instead of showing
#'   them one at a time
#' @param extended Logical. Start with the extended points shown
#' @return Invisibly, the number of plots shown or written
browse_cross_sections <- function(station = NULL, pdf = NULL, extended = TRUE) {
  all <- read_cross_sections(station, extended = TRUE)
  if (nrow(all) == 0) {
    cat("No cross sections", if (!is.null(station)) paste0(" for ", paste(station, collapse = ", ")), "\n", sep = "")
    return(invisible(0))
  }

  # Stations in the menus' order - by watershed - and each one's surveys by date
  st_order <- tryCatch(vapply(get_station_list(include_retired = TRUE), `[[`, character(1), "station_id"),
                       error = function(e) character(0))
  surveys <- unique(all[, c("station_id", "measured_on", "survey")])
  rank <- match(surveys$station_id, st_order)
  surveys <- surveys[order(ifelse(is.na(rank), Inf, rank), surveys$station_id, surveys$measured_on,
                           surveys$survey), ]
  n <- nrow(surveys)
  draw <- function(k, show_ext) {
    d <- all[all$survey == surveys$survey[k], ]
    if (!show_ext) d <- d[d$point_type == "measured", ]
    draw_cross_sections(d, position = paste0(k, " of ", n))
  }

  if (!is.null(pdf)) {
    grDevices::pdf(pdf, width = 11, height = 6)
    on.exit(grDevices::dev.off(), add = TRUE)
    for (k in seq_len(n)) draw(k, extended)
    cat("✓ ", n, " plot(s) written to ", pdf, "\n", sep = "")
    return(invisible(n))
  }

  k <- 1
  shown <- 0
  repeat {
    draw(k, extended)
    shown <- shown + 1
    has_ext <- any(all$point_type[all$survey == surveys$survey[k]] == "extended")
    cat(surveys$station_id[k], " - ", surveys$survey[k], "   (", k, " of ", n, ")\n", sep = "")
    cat("[Enter] next   b back",
        if (has_ext) paste0("   e ", if (extended) "hide" else "show", " extended points"),
        "   q quit: ", sep = "")
    a <- tolower(trimws(readline()))
    if (a == "q") break
    if (a == "e") { extended <- !extended; next }
    if (a == "b") { k <- max(1, k - 1); next }
    if (k == n) break
    k <- k + 1
  }
  invisible(shown)
}
