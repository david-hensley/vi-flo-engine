################################################################################
#                           GUT SURVEY FUNCTIONS                               #
#                                                                              #
# Reduces a paired-gauge field survey to the two numbers the metadata needs:   #
# the FALL between the two loggers' measuring points, and the REACH LENGTH     #
# between them along the channel. Slope is fall over reach.                    #
#                                                                              #
# Everything here takes values and returns values. Nothing prompts, nothing    #
# reads the console - the interactive half lives in ui_survey_gut_pair() in    #
# metadata_manager_functions.R. Kept apart so the arithmetic can be tested     #
# on its own, and so a mistake in it is a mistake in one place.                #
#                                                                              #
# THE FALL                                                                     #
#   One instrument setup sees a rebar datum at each logger. The backsight is   #
#   the upstream rebar, the foresight the downstream. A bigger rod reading     #
#   means a LOWER point. Each logger's measuring point (MP) sits a measured    #
#   offset BELOW the top of its rebar. So for each setup:                      #
#                                                                              #
#       fall = (FS + d_down) - (BS + d_up)                                     #
#                                                                              #
#   positive when the upstream MP is higher, which it should be. Several       #
#   independent setups are taken; the two that agree most closely are         #
#   averaged, provided they agree within the tolerance.                        #
#                                                                              #
# THE REACH                                                                    #
#   Summed horizontal distances from a TruPulse export, one leg per shot,      #
#   following the channel.                                                     #
#                                                                              #
# Both raw records are Product 0: the readings exactly as typed, in the units  #
# they were read in, and the TruPulse export exactly as it came off the        #
# device. The numbers written to metadata can always be recomputed from them.  #
#                                                                              #
# Requires: setup_functions.R; the survey records also table_functions.R       #
#           and TERMINAL_STATUSES from attribution_functions.R                 #
################################################################################


#### Units ####

# Rod units, offered up front because a rod is graduated one way and every
# reading off it is in that system. Feet-inches-eighths is the awkward one:
# it is three numbers, not a decimal.
ROD_UNITS <- c(
  ft_in_8 = "Feet, inches and eighths (architect's rod)",
  ft      = "Feet, decimal - tenths and hundredths (engineer's rod)",
  m       = "Meters",
  cm      = "Centimeters"
)

# Offsets are chosen independently of the rod. They are measured with a tape
# or a ruler, which may be in anything.
OFFSET_UNITS <- c(
  `in` = "Inches (decimal, e.g. 3.625)",
  cm   = "Centimeters",
  mm   = "Millimeters"
)

# Meters per unit
UNIT_TO_M <- c(m = 1, cm = 0.01, mm = 0.001, ft = 0.3048, `in` = 0.0254,
               yd = 0.9144)

#' Converts a length to meters
#' @param value Numeric
#' @param unit Character. One of names(UNIT_TO_M)
#' @return Numeric meters, NA if the unit is unknown
to_meters <- function(value, unit) {
  f <- UNIT_TO_M[unit]
  if (is.na(f)) return(NA_real_)
  unname(value * f)
}


#' Parses one rod reading as typed into meters
#'
#' Feet-inches-eighths is stored as three numbers - "4 7 3.5" is 4 ft 7 3.5/8
#' in. The workflow asks for each separately and joins them with spaces; this
#' also accepts commas, dashes or slashes between them. Feet and inches are
#' whole numbers, inches 0-11, because 12 inches is a foot. Eighths may carry
#' a decimal - a reading between two graduations is read as a half eighth -
#' but must be under 8.
#'
#' @param text Character. The reading as typed
#' @param unit Character. One of names(ROD_UNITS)
#' @return List with ok, value_m, and message (why it failed)
parse_rod_reading <- function(text, unit) {

  fail <- function(msg) list(ok = FALSE, value_m = NA_real_, message = msg)
  text <- trimws(as.character(text))
  if (!nzchar(text)) return(fail("Nothing entered"))

  if (unit == "ft_in_8") {
    parts <- strsplit(text, "[[:space:],/-]+")[[1]]
    parts <- parts[nzchar(parts)]
    if (length(parts) != 3) {
      return(fail("Expected three numbers: feet, inches, eighths"))
    }
    n <- suppressWarnings(as.numeric(parts))
    if (any(is.na(n)) || any(n < 0)) {
      return(fail("Feet, inches and eighths must be numbers, zero or more"))
    }
    if (n[1] != round(n[1])) return(fail("Feet must be a whole number"))
    if (n[2] != round(n[2])) return(fail("Inches must be a whole number - put the fraction in eighths"))
    if (n[2] > 11)  return(fail("Inches must be 0-11"))
    if (n[3] >= 8)  return(fail("Eighths must be less than 8"))
    inches <- n[1] * 12 + n[2] + n[3] / 8
    return(list(ok = TRUE, value_m = inches * 0.0254, message = NULL))
  }

  v <- suppressWarnings(as.numeric(text))
  if (is.na(v)) return(fail("Not a number"))
  if (v < 0)    return(fail("A rod reading cannot be negative"))

  m <- to_meters(v, unit)
  if (is.na(m)) return(fail(paste0("Unknown rod unit '", unit, "'")))
  list(ok = TRUE, value_m = m, message = NULL)
}


#' Formats a rod reading for display in its own units
#'
#' Eighths are shown as entered, not reduced - "4' 3 2/8"" rather than
#' "4' 3 1/4"" - so the display matches the notebook.
#'
#' @param text Character. The reading as stored
#' @param unit Character. Rod unit
#' @return Character, e.g. "4' 7 3/8"" or "1.482 m"
format_rod_reading <- function(text, unit) {
  text <- trimws(as.character(text))
  if (unit == "ft_in_8") {
    n <- strsplit(text, "[[:space:],/-]+")[[1]]
    n <- n[nzchar(n)]
    frac <- if (as.numeric(n[3]) == 0) "" else paste0(" ", n[3], "/8")
    return(paste0(n[1], "' ", n[2], frac, "\""))
  }
  paste0(text, " ", unit)
}


#' Formats a fall for display
#'
#' No plus sign - a fall is positive by definition. A negative one is not a
#' fall at all, and says so.
#'
#' @param fall_m Numeric
#' @return Character
format_fall <- function(fall_m) {
  if (is.na(fall_m)) return("(none)")
  if (fall_m < 0) {
    return(sprintf("%.4f m (a climb, not a fall)", fall_m))
  }
  sprintf("%.4f m", fall_m)
}


#### The fall ####

#' Fall between the two measuring points, one value per setup
#'
#' fall = (FS + d_down) - (BS + d_up), everything in meters. The offsets are
#' measured DOWNWARD from the top of the rebar to the measuring point, so a
#' measuring point below its rebar has a positive offset.
#'
#' @param bs_m Numeric vector. Backsight (upstream rebar) readings
#' @param fs_m Numeric vector. Foresight (downstream rebar) readings
#' @param d_up_m Numeric. Offset at the upstream logger
#' @param d_down_m Numeric. Offset at the downstream logger
#' @return Numeric vector, positive when upstream is higher
compute_falls <- function(bs_m, fs_m, d_up_m, d_down_m) {
  (fs_m + d_down_m) - (bs_m + d_up_m)
}


#' Finds the two setups that agree most closely
#'
#' With one setup there is nothing to check it against, and it is returned
#' as such - the caller decides whether to accept an unchecked value. With
#' two or more, every pair is compared and the closest taken. Within
#' tolerance, their mean is the fall.
#'
#' @param falls Numeric vector, one per setup
#' @param tolerance_m Numeric. Agreement threshold (default 10 mm)
#' @return List: n, single (logical), i, j (setup numbers), diff_m, within
#'   (logical), fall_m (the mean, or the single value)
select_agreeing_pair <- function(falls, tolerance_m = 0.010) {

  n <- length(falls)
  if (n == 0) stop("No setups to select from")

  if (n == 1) {
    return(list(n = 1, single = TRUE, i = 1L, j = NA_integer_,
                diff_m = NA_real_, within = NA, fall_m = falls[1]))
  }

  best <- NULL
  for (a in 1:(n - 1)) {
    for (b in (a + 1):n) {
      d <- abs(falls[a] - falls[b])
      if (is.null(best) || d < best$d) best <- list(a = a, b = b, d = d)
    }
  }

  # Rounded before comparing: 10 mm exactly should pass, and floating point
  # turns 0.010 into 0.01000000000000001 often enough to matter
  within <- round(best$d, 6) <= tolerance_m

  list(n = n, single = FALSE, i = best$a, j = best$b, diff_m = best$d,
       within = within, fall_m = mean(falls[c(best$a, best$b)]))
}


#### The reach ####

#' Reads a TruPulse project export
#'
#' The export is a plain-text report: a header carrying "Units:", then one
#' block per measurement with "Horizontal Distance: 7.67 Meters". Only the
#' horizontal distances matter - the target height is arbitrary, so the
#' vertical figures say nothing about the fall.
#'
#' Refuses rather than guesses. Every leg must carry the header's unit, every
#' leg must have a number, and the count must match "Total Measurements" -
#' a leg that failed to parse would otherwise just make the reach shorter.
#'
#' @param path Character. Path to the .txt export
#' @return List: ok, message, unit (as written), unit_code, legs (native
#'   units), legs_m, total (native), total_m, dates (Date vector, one per leg)
read_trupulse_export <- function(path) {

  fail <- function(msg) list(ok = FALSE, message = msg)

  if (!file.exists(path)) return(fail("File not found"))
  lines <- tryCatch(readLines(path, warn = FALSE, encoding = "UTF-8"),
                    error = function(e) NULL)
  if (is.null(lines)) return(fail("Could not read the file"))
  lines <- trimws(lines)

  unit_word_to_code <- function(w) {
    w <- tolower(trimws(w))
    if (w %in% c("meters", "meter", "meters", "meter", "m"))  return("m")
    if (w %in% c("feet", "foot", "ft"))                      return("ft")
    if (w %in% c("yards", "yard", "yd"))                     return("yd")
    NA_character_
  }

  #### Header ####
  unit_line <- grep("^Units:", lines, value = TRUE)
  if (length(unit_line) == 0) {
    return(fail("No 'Units:' line - this does not look like a TruPulse export"))
  }
  unit_word <- trimws(sub("^Units:", "", unit_line[1]))
  unit_code <- unit_word_to_code(unit_word)
  if (is.na(unit_code)) {
    return(fail(paste0("Unrecognized unit '", unit_word, "'")))
  }

  declared <- NA_integer_
  total_line <- grep("^Total Measurements:", lines, value = TRUE)
  if (length(total_line) > 0) {
    declared <- suppressWarnings(as.integer(
      trimws(sub("^Total Measurements:", "", total_line[1]))))
  }

  #### Legs ####
  hd_lines <- grep("^Horizontal Distance:", lines, value = TRUE)
  if (length(hd_lines) == 0) {
    return(fail("No 'Horizontal Distance' lines found"))
  }

  body  <- trimws(sub("^Horizontal Distance:", "", hd_lines))
  value <- suppressWarnings(as.numeric(sub("^([-0-9.]+).*$", "\\1", body)))
  word  <- trimws(sub("^[-0-9.]+", "", body))

  if (any(is.na(value))) {
    bad <- which(is.na(value))
    return(fail(paste0("Leg(s) ", paste(bad, collapse = ", "),
                       " have no horizontal distance (", body[bad[1]], ")")))
  }
  if (any(value <= 0)) {
    return(fail("A horizontal distance of zero or less is not a leg"))
  }

  leg_codes <- vapply(word, unit_word_to_code, character(1), USE.NAMES = FALSE)
  if (any(is.na(leg_codes) | leg_codes != unit_code)) {
    return(fail(paste0("Legs are not all in the header's unit (", unit_word,
                       ") - refusing to mix units")))
  }

  if (!is.na(declared) && declared != length(value)) {
    return(fail(paste0("Header says ", declared, " measurements but ",
                       length(value), " horizontal distances were found")))
  }

  #### Dates, for a check against the survey date ####
  date_lines <- grep("^Date:", lines, value = TRUE)
  dates <- as.Date(trimws(sub("^Date:", "", date_lines)), format = "%m/%d/%Y")

  list(ok = TRUE, message = NULL,
       unit = unit_word, unit_code = unit_code,
       legs = value, legs_m = to_meters(value, unit_code),
       total = sum(value), total_m = to_meters(sum(value), unit_code),
       dates = dates)
}


#' Writes out the reach arithmetic for display
#' @param parsed List from read_trupulse_export()
#' @return Character, e.g. "7.67 + 16.49 = 24.16 m"
format_reach_arithmetic <- function(parsed) {
  u <- parsed$unit_code
  # sprintf, not format(): format() pads every leg to the widest one, which
  # put a stray space in front of a short first leg
  sum_line <- paste0(paste(sprintf("%.2f", parsed$legs), collapse = " + "),
                     " = ", sprintf("%.2f", parsed$total), " ", u)
  if (u != "m") {
    sum_line <- paste0(sum_line, " = ", sprintf("%.2f", parsed$total_m), " m")
  }
  sum_line
}


#### Slope ####

#' Hydraulic slope from fall and reach
#'
#' Higher minus lower over reach, so always positive. Which logger is primary
#' does not enter into it: role says which logger is the anchor, not which
#' way the water runs.
#'
#' @param fall_m Numeric. Upstream MP minus downstream MP
#' @param reach_m Numeric. Along-channel distance
#' @return Numeric, NA if either is missing
compute_slope <- function(fall_m, reach_m) {
  if (is.na(fall_m) || is.na(reach_m) || reach_m <= 0) return(NA_real_)
  abs(fall_m) / reach_m
}


#### Product 0: where the raw records live ####

#' A gut survey Product 0 folder
#'
#' Two, by what was surveyed: `slope/` for the falls and reaches between a
#' pair's loggers, `cross_sections/` for the channel's shape across. Flat
#' within each, not one folder per station - the filenames carry the station.
#' Pond surveys will get a sibling folder under surveys/.
#'
#' @param kind "slope" or "cross_sections"
#' @param create Logical. Create it if missing
#' @return Character. Absolute path
get_gut_survey_dir <- function(kind = c("slope", "cross_sections"), create = TRUE) {
  kind <- match.arg(kind)
  d <- file.path(wds("discrete"), "surveys", "gut_surveys", kind)
  if (create && !dir.exists(d)) dir.create(d, recursive = TRUE)
  d
}


#' Builds a standard survey filename
#'
#' <station_id>_<quantity>_<method>_<YYYYMMDD>.<ext>. A second survey of the
#' same quantity by the same method on the same day gets _2, _3 rather than
#' overwriting the first - both are records of something that happened.
#'
#' @param station_id Character, e.g. "bta2_hydro"
#' @param quantity Character. "fall" or "reach"
#' @param method Character, e.g. "rod", "trupulse"
#' @param survey_date Character or Date
#' @param ext Character. Extension without the dot
#' @param dir Character. Folder to check for collisions, NULL to skip
#' @return Character. Filename only
build_survey_filename <- function(station_id, quantity, method, survey_date,
                                  ext, dir = NULL) {
  stem <- paste(station_id, quantity, method,
                format(as.Date(survey_date), "%Y%m%d"), sep = "_")
  name <- paste0(stem, ".", ext)
  if (is.null(dir)) return(name)

  k <- 1
  while (file.exists(file.path(dir, name))) {
    k <- k + 1
    name <- paste0(stem, "_", k, ".", ext)
  }
  name
}


#' Whether a filename already follows the survey naming standard
#' @param filename Character
#' @return Logical
is_standard_survey_filename <- function(filename) {
  grepl("^[a-z][a-z0-9]*_[a-z0-9]+_(fall|reach)_[a-z0-9]+_[0-9]{8}(_[0-9]+)?\\.[a-z]+$",
        filename)
}


#' Builds the rod-survey Product 0 table
#'
#' One row per number read in the field: each backsight and foresight, and
#' the two offsets. Readings are kept exactly as typed, beside their unit and
#' their value in meters, so the conversion itself can be checked later.
#' Which setups were accepted is a DECISION about the readings, not a reading,
#' and goes in the maintenance log rather than here.
#'
#' @param station_id Character
#' @param survey_date Character
#' @param upstream_serial,downstream_serial Character
#' @param bs_text,fs_text Character vectors. Readings as typed, one per setup
#' @param rod_unit Character
#' @param d_up_text,d_down_text Character. Offsets as typed
#' @param offset_unit Character
#' @return Data frame
build_fall_rod_table <- function(station_id, survey_date,
                                 upstream_serial, downstream_serial,
                                 bs_text, fs_text, rod_unit,
                                 d_up_text, d_down_text, offset_unit) {
  n <- length(bs_text)
  conv <- function(x) vapply(x, function(t) parse_rod_reading(t, rod_unit)$value_m,
                             numeric(1), USE.NAMES = FALSE)

  sights <- data.frame(
    station_id    = station_id,
    survey_date   = survey_date,
    setup         = rep(seq_len(n), each = 2),
    sight         = rep(c("BS", "FS"), n),
    end           = rep(c("upstream", "downstream"), n),
    device_serial = rep(c(upstream_serial, downstream_serial), n),
    entered       = as.vector(rbind(bs_text, fs_text)),
    unit          = rod_unit,
    value_m       = round(as.vector(rbind(conv(bs_text), conv(fs_text))), 5),
    stringsAsFactors = FALSE
  )

  offsets <- data.frame(
    station_id    = station_id,
    survey_date   = survey_date,
    setup         = NA_integer_,
    sight         = "offset",
    end           = c("upstream", "downstream"),
    device_serial = c(upstream_serial, downstream_serial),
    entered       = c(d_up_text, d_down_text),
    unit          = offset_unit,
    value_m       = round(c(to_meters(as.numeric(d_up_text), offset_unit),
                            to_meters(as.numeric(d_down_text), offset_unit)), 5),
    stringsAsFactors = FALSE
  )

  rbind(sights, offsets)
}


#' Writes the rod-survey Product 0 file
#' @param table Data frame from build_fall_rod_table()
#' @param path Character. Full destination path
#' @return TRUE, or an error message
write_fall_rod_file <- function(table, path) {
  tryCatch({
    if (file.exists(path)) stop("A file already exists at ", path)
    write.csv(table, path, row.names = FALSE)
    if (!file.exists(path)) stop("File was not found on disk after writing")
    TRUE
  }, error = function(e) conditionMessage(e))
}


#' Files a TruPulse export under its standard name
#'
#' A rename where possible. Where the source is on another volume, a copy
#' confirmed on disk before the original is removed, so a failure never loses
#' the only copy.
#'
#' @param from Character. Current path
#' @param to Character. Standard path
#' @return TRUE, or an error message
archive_trupulse_export <- function(from, to) {
  tryCatch({
    if (normalizePath(from, mustWork = FALSE) == normalizePath(to, mustWork = FALSE)) {
      return(TRUE)
    }
    if (file.exists(to)) stop("A file already exists at ", to)
    if (!file.rename(from, to)) {
      if (!file.copy(from, to)) stop("Could not copy the export")
      if (!file.exists(to)) stop("Copy was not found on disk")
      file.remove(from)
    }
    TRUE
  }, error = function(e) conditionMessage(e))
}


#### The survey records ####
#
# surveys.csv holds what was measured: one row per distance between two named
# points. Anything else - one logger's sensor relative to another's, which is
# what a hydraulic slope needs - is computed here by chaining rows, never
# stored, so re-surveying one link never leaves another value silently wrong.

#' Loads surveys.csv
#'
#' @return Data frame. measured_on as Date, value numeric. Empty, with the
#'   schema's columns, if nothing has been surveyed yet
load_surveys <- function() {
  read_table("surveys", remember = FALSE)
}


#' Every vertical link the survey records make, both ways
#'
#' A height_cm row with both points named says how far one point sits above
#' another. Each becomes two links - up and down - between points written
#' "unique_id|point". Where the same two points were surveyed more than once,
#' the newest survey stands; how older ones might be weighed is decided with
#' Product 3. A row whose points were not recorded links nothing.
#'
#' @param surveys Data frame from load_surveys()
#' @return Data frame: from, to, value - how far `to` sits above `from`, in cm
survey_links <- function(surveys) {
  h <- surveys[surveys$quantity == "height_cm" &
                 !is.na(surveys$point) & !is.na(surveys$relative_to) &
                 !is.na(surveys$value), , drop = FALSE]
  if (nrow(h) == 0) {
    return(data.frame(from = character(0), to = character(0), value = numeric(0),
                      stringsAsFactors = FALSE))
  }
  ref_id <- ifelse(is.na(h$relative_to_id), h$unique_id, h$relative_to_id)
  a <- paste(h$unique_id, h$point, sep = "|")        # the point measured
  b <- paste(ref_id, h$relative_to, sep = "|")       # the point it sits above
  pair <- ifelse(a < b, paste(a, b), paste(b, a))
  newest <- order(pair, h$measured_on, decreasing = TRUE)
  keep <- newest[!duplicated(pair[newest])]
  links <- data.frame(from  = c(b[keep], a[keep]),
                      to    = c(a[keep], b[keep]),
                      value = c(h$value[keep], -h$value[keep]),
                      stringsAsFactors = FALSE)

  # A carried row says its points did not move when the logger was replaced:
  # the new logger's rebar top IS the old one's. So each of its points is
  # joined to the same point on the logger it was carried from, at no height
  # - which is what lets a secondary surveyed against the old primary still
  # chain to the new one
  cr <- h[!is.na(h$carried_from), , drop = FALSE]
  if (nrow(cr) > 0) {
    same <- unique(rbind(
      data.frame(x = paste(cr$unique_id, cr$point, sep = "|"),
                 y = paste(cr$carried_from, cr$point, sep = "|")),
      data.frame(x = paste(cr$unique_id, cr$relative_to, sep = "|"),
                 y = paste(cr$carried_from, cr$relative_to, sep = "|"))[
                   is.na(cr$relative_to_id), , drop = FALSE]))
    links <- rbind(links,
                   data.frame(from = c(same$x, same$y), to = c(same$y, same$x),
                              value = 0, stringsAsFactors = FALSE))
  }
  links
}


#' How far one point sits above another, chained through the surveys
#'
#' Walks the survey links from one point to the other, adding heights as it
#' goes: Dor-2025b's sensor, down to its rebar top, across to Dor-2025a's
#' rebar top, down to Dor-2025a's sensor.
#'
#' @param unique_id,point The point asked about
#' @param ref_id,ref_point The point it is measured from
#' @param surveys Data frame from load_surveys(), or NULL to read
#' @return Numeric, centimeters: how far the first point sits above the
#'   second. NA if no chain of surveys joins them
survey_height <- function(unique_id, point, ref_id, ref_point, surveys = NULL) {
  if (is.null(surveys)) surveys <- load_surveys()
  start <- paste(ref_id, ref_point, sep = "|")
  goal  <- paste(unique_id, point, sep = "|")
  if (start == goal) return(0)
  links <- survey_links(surveys)

  # Breadth-first from the reference: each point reached carries its height
  # above the reference
  reached <- setNames(0, start)
  frontier <- start
  while (length(frontier) > 0) {
    nxt <- character(0)
    for (f in frontier) {
      out <- links[links$from == f & !links$to %in% names(reached), , drop = FALSE]
      for (k in seq_len(nrow(out))) {
        reached[out$to[k]] <- reached[[f]] + out$value[k]
        if (out$to[k] == goal) return(round(unname(reached[[goal]]), 4))
        nxt <- c(nxt, out$to[k])
      }
    }
    frontier <- nxt
  }
  NA_real_
}


#' The deployments that stand in the same place as this one
#'
#' A logger replaced in the same housing, with surveys carried over, sits
#' where the old one sat. Followed both ways and through several
#' replacements.
#'
#' @return Character unique_ids, this one included
survey_same_place <- function(unique_id, surveys) {
  cr <- surveys[!is.na(surveys$carried_from), c("unique_id", "carried_from"), drop = FALSE]
  found <- unique_id
  repeat {
    more <- unique(c(cr$carried_from[cr$unique_id %in% found],
                     cr$unique_id[cr$carried_from %in% found]))
    more <- setdiff(more, found)
    if (length(more) == 0) return(found)
    found <- c(found, more)
  }
}


#' The reach between two loggers, as surveyed
#'
#' Either way round: a reach measured from the primary to the secondary is
#' the same distance. A logger replaced in the same housing keeps its
#' predecessor's reaches. The newest survey stands.
#'
#' @return Numeric, meters, or NA if never surveyed
survey_reach <- function(unique_id, ref_id, surveys = NULL) {
  if (is.null(surveys)) surveys <- load_surveys()
  a <- survey_same_place(unique_id, surveys)
  b <- survey_same_place(ref_id, surveys)
  r <- surveys[surveys$quantity == "reach_m" & !is.na(surveys$value) &
                 ((surveys$unique_id %in% a & surveys$relative_to_id %in% b) |
                    (surveys$unique_id %in% b & surveys$relative_to_id %in% a)),
               , drop = FALSE]
  if (nrow(r) == 0) return(NA_real_)
  r$value[order(r$measured_on, decreasing = TRUE)][1]
}


#' What each current deployment still needs surveyed
#'
#' What each station type needs is set out in data/DATA_DICTIONARY.md:
#'
#'   weather   sensor above ground
#'   pond      sensor above bed
#'   hydro     sensor above bed, every logger; and for a secondary or tertiary,
#'             its sensor chained to the primary's, and a reach to the primary
#'
#' Never recorded as missing - worked out here each time, and cleared by a
#' measurement. The overflow is surveyed only at some stations, so it is never
#' listed.
#'
#' A height counts however it was recorded. A survey is written as the higher
#' point above the lower, so a sensor dug in below the bed is saved as the bed
#' above the sensor - and one measured through the rebar, sensor and bed each
#' against its top, joins them as surely as a direct tape. Asked of
#' survey_height(), which follows the links both ways and through other
#' points; looking only for a row reading "sensor above bed" kept sr1_hydro on
#' the to-do list after its survey, from November 2026.
#'
#' @param metadata Data frame of device_metadata rows, or NULL to read. Only
#'   rows whose status is not terminal are considered
#' @param surveys Data frame from load_surveys(), or NULL to read
#' @return Data frame: station_id, unique_id, device_name, need, where need is
#'   "sensor height" or "fall to primary" or "reach to primary" or
#'   "no primary", and detail, a sentence saying what is missing
survey_needs <- function(metadata = NULL, surveys = NULL) {
  if (is.null(metadata)) metadata <- read_table("device_metadata", remember = FALSE)
  if (is.null(surveys)) surveys <- load_surveys()
  current <- metadata[!tolower(metadata$status) %in% TERMINAL_STATUSES, , drop = FALSE]

  found <- list()
  add <- function(r, need, detail) {
    found[[length(found) + 1]] <<- data.frame(
      station_id = r$station_id, unique_id = r$unique_id,
      device_name = r$device_name, need = need, detail = detail,
      stringsAsFactors = FALSE)
  }
  surveyed <- function(uid, point, ref) {
    !is.na(survey_height(uid, point, uid, ref, surveys))
  }

  for (i in seq_len(nrow(current))) {
    r <- current[i, ]
    type <- tolower(r$station_type)
    if (type == "weather" && !surveyed(r$unique_id, "sensor", "ground")) {
      add(r, "sensor height", "sensor height above the ground")
    }
    if (type %in% c("hydro", "pond") && !surveyed(r$unique_id, "sensor", "bed")) {
      add(r, "sensor height", "sensor height above the bed")
    }
    role <- tolower(as.character(r$device_role))
    if (type == "hydro" && !is.na(role) && role %in% c("secondary", "tertiary")) {
      p <- current[current$station_id == r$station_id &
                     tolower(as.character(current$device_role)) %in% "primary", ,
                   drop = FALSE]
      if (nrow(p) != 1) {
        add(r, "no primary", paste0("the station has ", nrow(p),
                                    " current primaries, so nothing to survey against"))
        next
      }
      if (is.na(survey_height(r$unique_id, "sensor", p$unique_id, "sensor", surveys))) {
        add(r, "fall to primary",
            paste0("its sensor cannot be chained to ", p$device_name, "'s"))
      }
      if (is.na(survey_reach(r$unique_id, p$unique_id, surveys))) {
        add(r, "reach to primary", paste0("no reach to ", p$device_name))
      }
    }
  }

  if (length(found) == 0) {
    return(data.frame(station_id = character(0), unique_id = character(0),
                      device_name = character(0), need = character(0),
                      detail = character(0), stringsAsFactors = FALSE))
  }
  do.call(rbind, found)
}



#### Writing survey records ####

#' One survey row, in the table's columns
#'
#' @param station_id,unique_id The logger measured
#' @param measured_on Date, or text a date can be read from
#' @param quantity One of SURVEY_QUANTITIES
#' @param point,relative_to Points from SURVEY_POINTS, or NA if not recorded
#' @param value In the quantity's unit
#' @param relative_to_id The other logger, when relative_to is on it
#' @param method One of SURVEY_METHODS
#' @param carried_from The logger this row was copied from, if carried
#' @param notes Free text
#' @return One-row data frame
survey_row <- function(station_id, unique_id, measured_on, quantity, point, value,
                       relative_to, relative_to_id = NA, method, carried_from = NA,
                       notes = NA) {
  data.frame(station_id = station_id, unique_id = unique_id,
             measured_on = as.Date(measured_on), quantity = quantity,
             point = as.character(point), value = as.numeric(value),
             relative_to = as.character(relative_to),
             relative_to_id = as.character(relative_to_id), method = method,
             carried_from = as.character(carried_from),
             notes = if (is.null(notes) || (length(notes) == 1 && !is.na(notes) && !nzchar(notes)))
               NA_character_ else as.character(notes),
             stringsAsFactors = FALSE)
}


#' Why a survey row cannot be recorded, or NULL if it can
#'
#' The same rules validate_metadata() checks across the table, applied to new
#' rows before they are written, so a workflow can never add one the check
#' would then report.
#'
#' @param rows Data frame of survey rows
#' @param metadata Data frame of device rows, or NULL to read
#' @return Character messages, or NULL
survey_row_problems <- function(rows, metadata = NULL) {
  if (is.null(metadata)) metadata <- read_table("device_metadata", remember = FALSE)
  out <- character(0)
  for (i in seq_len(nrow(rows))) {
    r <- rows[i, ]
    say <- function(msg) out <<- c(out, paste0("row ", i, ": ", msg))
    if (!r$quantity %in% SURVEY_QUANTITIES) say(paste0("unknown quantity '", r$quantity, "'"))
    if (!r$method %in% SURVEY_METHODS) say(paste0("unknown method '", r$method, "'"))
    for (p in c(r$point, r$relative_to)) {
      if (!is.na(p) && !p %in% SURVEY_POINTS) say(paste0("unknown point '", p, "'"))
    }
    if (is.na(r$value)) say("no value")
    if (is.na(r$measured_on)) say("no date")
    if (!r$unique_id %in% metadata$unique_id) say(paste0("no logger ", r$unique_id))
    if (!is.na(r$relative_to_id) && !r$relative_to_id %in% metadata$unique_id) {
      say(paste0("no logger ", r$relative_to_id))
    }
    if (r$quantity == "reach_m") {
      if (!is.na(r$point) || !is.na(r$relative_to)) say("a reach runs between loggers, not points")
      if (is.na(r$relative_to_id)) say("a reach needs the other logger")
      if (!is.na(r$value) && r$value <= 0) say("a reach is a length, so positive")
    }
    if (r$quantity == "height_cm") {
      if (is.na(r$point) != is.na(r$relative_to)) {
        say("a height needs both points, or neither if not recorded")
      }
      if (!is.na(r$point) && !is.na(r$relative_to) && r$point == r$relative_to &&
          (is.na(r$relative_to_id) || r$relative_to_id == r$unique_id)) {
        say("a point is not above itself")
      }
    }
  }
  if (length(out) == 0) NULL else out
}


#' Adds survey rows to surveys.csv
#'
#' @param rows Data frame of survey rows, as survey_row() makes them
#' @return TRUE, or an error message - nothing written if any row is wrong
add_survey_rows <- function(rows) {
  tryCatch({
    problems <- survey_row_problems(rows)
    if (!is.null(problems)) return(paste(problems, collapse = "; "))
    append_rows("surveys", rows[, names(TABLE_SCHEMA$surveys$columns), drop = FALSE])
    TRUE
  }, error = function(e) paste0("Could not record the survey: ", conditionMessage(e)))
}


#' Removes one survey row
#'
#' For a row entered by mistake. A measurement superseded by a newer one is
#' kept - the newest stands, and the older is history.
#'
#' @param row One-row data frame, as load_surveys() returned it
#' @return TRUE, or an error message
remove_survey_row <- function(row) {
  tryCatch({
    s <- read_table("surveys")
    key <- function(d) do.call(paste, c(lapply(d[, names(TABLE_SCHEMA$surveys$columns)],
                                                as.character), sep = "\r"))
    hit <- which(key(s) == key(row))
    if (length(hit) == 0) return("That row is no longer in surveys.csv")
    write_table_or_stop("surveys", s[-hit[1], , drop = FALSE],
                        intent = "removing a survey row")
    TRUE
  }, error = function(e) paste0("Could not remove the row: ", conditionMessage(e)))
}


#' A logger's latest survey of each distance it holds
#'
#' One row per distinct measurement - the same two points, or the same reach -
#' the newest of each. What a replacement offers to carry over.
#'
#' @return Data frame of survey rows
latest_surveys <- function(unique_id, surveys = NULL) {
  if (is.null(surveys)) surveys <- load_surveys()
  mine <- surveys[surveys$unique_id == unique_id, , drop = FALSE]
  if (nrow(mine) == 0) return(mine)
  what <- paste(mine$quantity, mine$point, mine$relative_to, mine$relative_to_id)
  o <- order(what, mine$measured_on, decreasing = TRUE)
  mine <- mine[o, , drop = FALSE]
  mine[!duplicated(what[o]), , drop = FALSE]
}


#' One survey row as a sentence
#'
#' "rebar 24.94 cm above sensor - tape, 2026-10-14", with another logger
#' named by its device name.
#'
#' @param r One survey row
#' @param metadata Data frame of device rows, for names
#' @param with_logger Logical. Start with the logger measured
#' @return Character
describe_survey_row <- function(r, metadata, with_logger = FALSE) {
  name <- function(uid) {
    n <- metadata$device_name[match(uid, metadata$unique_id)]
    if (is.na(n)) uid else n
  }
  what <- if (r$quantity == "reach_m") {
    paste0("reach ", r$value, " m to ", name(r$relative_to_id))
  } else if (is.na(r$point)) {
    paste0(r$value, " cm",
           if (!is.na(r$relative_to_id)) paste0(" relative to ", name(r$relative_to_id)) else "",
           " (points not recorded)")
  } else {
    paste0(r$point, " ", r$value, " cm above ",
           if (!is.na(r$relative_to_id)) paste0(name(r$relative_to_id), "'s ") else "",
           r$relative_to)
  }
  paste0(if (with_logger) paste0(name(r$unique_id), ": ") else "", what,
         " - ", r$method, ", ", format(r$measured_on),
         if (!is.na(r$carried_from)) paste0(", carried from ", name(r$carried_from)) else "")
}
