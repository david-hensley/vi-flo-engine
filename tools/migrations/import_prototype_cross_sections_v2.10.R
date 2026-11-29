################################################################################
# import_prototype_cross_sections_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop - fb2's survey written again the same day,
#          once its banks were mirrored
#
# Brings the prototype's channel cross sections into VI-FLO, from
# gutsurveys.csv in vi-flo-prototype: three sections at each of eight
# stations, measured with a level and rod, the tripod in the thalweg. The
# file has no dates; it was written on 3 September 2023, so every survey is
# dated on or before that day.
#
#     Dorothea -> dor2_hydro    RB         -> rb2_hydro
#     TR1      -> tr1_hydro     FB         -> fb2_hydro
#     TR2      -> tr2_hydro     SR1, SR2   -> sr1_hydro, sr2_hydro
#     Jolly Hill -> lg1_hydro
#
# Left out: River, which has no station by decision; Bethlehem, never
# recorded; and the old Adventure, a gauge at the mouth of the western
# tributary, not where bta2_hydro stands - bta2 has its own sections from
# October 2026.
#
# The prototype added points nobody measured, to close each section:
#
#   - caps carrying a section up to about 5 m above its bed, and walls 0.00001 m
#     past a last shot. Kept, marked `extended`, for flows above the surveyed
#     banks; tr2's are the walls of its concrete channel
#   - at rb2 and fb2, a point worked out where a bank was shot to a given
#     height. Dropped where it lies inside the bank's last measured shot, on
#     the measured line, adding nothing (rb2); kept as `extended` where it lies
#     outside it, carrying the bank further (fb2's right bank)
#
# A point is taken as not measured if its distance was written to more than
# four decimals - worked out, not read off a tape - or if it carries its
# section's highest reading on both banks, as the closing points do. Fish
# Bay's left-bank tops are the exception, confirmed in conversation: each
# shares its reading with a worked-out point on the right bank, which was
# computed to match it, and is itself a real shot.
#
# Fish Bay's banks were recorded the other way round. At fb2 the wall is on
# the right looking downstream and the gentler slope into the forest on the
# left (David, from the site, November 2026), the reverse of what the file's
# left and right give; its sections are mirrored to match, and each point's
# notes say which bank the file had.
#
# Each section is measured from its own thalweg; rod readings are feet,
# converted, distances meters; the left bank, looking downstream, negative.
# gutsurveys.csv is copied beside the surveys, unchanged, as their raw record:
# prototype_gutsurveys.csv.
#
# RUN ONCE, on either machine: the files reach the other through Box. Run
# again, it does nothing. A survey file already there with different content
# stops it with nothing written.
#
# Usage, after start.R, with the path to the prototype's gutsurveys.csv:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/import_prototype_cross_sections_v2.10.R"))
#   import_prototype_cross_sections("C:/.../gutsurveys.csv")                  # dry run
#   import_prototype_cross_sections("C:/.../gutsurveys.csv", dry_run = FALSE)
################################################################################

PROTO_STATIONS <- c(Dorothea = "dor2_hydro", TR1 = "tr1_hydro", TR2 = "tr2_hydro",
                    RB = "rb2_hydro", FB = "fb2_hydro", SR1 = "sr1_hydro",
                    SR2 = "sr2_hydro", `Jolly Hill` = "lg1_hydro")
PROTO_DATE <- as.Date("2023-09-03")
PROTO_RAW <- "prototype_gutsurveys.csv"

# Sites whose banks the file has the wrong way round
PROTO_MIRRORED <- c("FB")

# Measured after all: Fish Bay's left-bank tops, as the file names the banks
# (site, rep, bank, dist)
PROTO_MEASURED <- data.frame(site = "FB", rep = 1:3, bank = "left",
                             dist = c(3.822, 3.56, 3.794), stringsAsFactors = FALSE)

#' Classifies each prototype point: measured, extended or dropped
#'
#' @param p Data frame: site, rep, bank, dist, alt (rod reading, feet)
#' @return `p` with height (m above the rod's zero, larger is higher) and
#'   kind ("measured", "extended", "dropped")
proto_classify <- function(p) {
  decimals <- vapply(p$dist, function(e) {
    nchar(sub("^[^.]*\\.?", "", format(e, digits = 12, scientific = FALSE)))
  }, integer(1))
  worked <- decimals > 4
  closing <- rep(FALSE, nrow(p))
  for (k in split(seq_len(nrow(p)), paste(p$site, p$rep))) {
    top <- min(p$alt[k])
    s <- k[abs(p$alt[k] - top) < 1e-6]
    if (length(unique(p$bank[s])) == 2) closing[s] <- TRUE
  }
  invented <- worked | closing
  for (i in seq_len(nrow(PROTO_MEASURED))) {
    m <- PROTO_MEASURED[i, ]
    invented[p$site == m$site & p$rep == m$rep & p$bank == m$bank & abs(p$dist - m$dist) < 1e-9] <- FALSE
  }

  # Outside the bank's last measured shot, a point carries the bank further:
  # extended. Inside it, it lies on the measured line and adds nothing
  p$height <- -p$alt * 0.3048
  p$kind <- "measured"
  for (k in split(seq_len(nrow(p)), paste(p$site, p$rep, p$bank))) {
    real <- k[!invented[k]]
    last <- if (length(real) > 0) max(p$dist[real]) else -Inf
    for (j in k[invented[k]]) p$kind[j] <- if (p$dist[j] > last) "extended" else "dropped"
  }
  p
}

#' One station's tidy cross-section rows from the prototype's
#'
#' @param p Data frame from proto_classify(), one site
#' @param station Character. The station id
#' @return Data frame with CROSS_SECTION_COLUMNS
proto_rows <- function(p, station) {
  p <- p[p$kind != "dropped", ]
  p$mirrored <- p$site %in% PROTO_MIRRORED
  p$true_bank <- ifelse(p$mirrored, ifelse(p$bank == "left", "right", "left"), p$bank)
  p$offset <- ifelse(p$true_bank == "left", -p$dist, p$dist)
  p <- p[order(p$rep, p$offset), ]
  p$point <- ave(seq_len(nrow(p)), p$rep, FUN = seq_along)
  p$height_m <- thalweg_heights(p$height, p$rep, p$kind)
  data.frame(station_id = station, measured_on = PROTO_DATE, date_is = "on_or_before",
             section = as.character(p$rep), point = p$point, offset_m = p$offset,
             height_m = p$height_m, point_type = p$kind, method = "level",
             source = PROTO_RAW,
             notes = paste0(p$true_bank, " bank", ifelse(p$mirrored, paste0(" (", p$bank, " in the file)"), "")),
             stringsAsFactors = FALSE)
}

import_prototype_cross_sections <- function(from, dry_run = TRUE) {
  if (!nzchar(Sys.getenv("VI_FLO_DATA_ROOT"))) {
    stop("VI_FLO_DATA_ROOT is not set - run start.R first.", call. = FALSE)
  }
  if (missing(from) || !file.exists(from)) {
    stop("Give the path to the prototype's gutsurveys.csv", call. = FALSE)
  }
  raw <- utils::read.csv(from, stringsAsFactors = FALSE)
  need <- c("site", "rep", "bank", "dist", "alt")
  if (!all(need %in% names(raw))) {
    stop("Not gutsurveys.csv - expected columns ", paste(need, collapse = ", "), call. = FALSE)
  }
  dir <- cross_section_dir(create = !dry_run)
  cat("\nPrototype cross sections -> ", dir, if (dry_run) "  (dry run)", "\n\n", sep = "")

  p <- proto_classify(raw[raw$site %in% names(PROTO_STATIONS), need])
  left_out <- setdiff(unique(raw$site), names(PROTO_STATIONS))
  known <- tryCatch(unique(load_zentra_metadata()$station_id), error = function(e) character(0))

  plan <- list()
  for (site in names(PROTO_STATIONS)) {
    st <- PROTO_STATIONS[[site]]
    d <- p[p$site == site, ]
    if (nrow(d) == 0) next
    rows <- proto_rows(d, st)
    problems <- cross_section_problems(rows)
    if (length(problems) > 0) {
      stop(st, ": ", paste(problems, collapse = "; "), " - nothing written", call. = FALSE)
    }
    file <- cross_section_filename(st, "rod", PROTO_DATE)
    path <- file.path(dir, file)
    state <- "new"
    if (file.exists(path)) {
      had <- read_cross_sections(st, extended = TRUE, dir = dir)
      had <- had[had$survey == sub("\\.csv$", "", file), ]
      same <- nrow(had) == nrow(rows) &&
        isTRUE(all.equal(round(had$height_m, 4), round(rows$height_m[order(rows$section, rows$point)], 4)))
      state <- if (same) "already there" else "clash"
    }
    plan[[st]] <- list(site = site, file = file, path = path, rows = rows, state = state, d = d)

    n_sec <- length(unique(rows$section))
    cat(sprintf("  %-11s <- %-11s %d section%s, %d points measured, %d extended, %d dropped%s%s\n",
                st, site, n_sec, if (n_sec == 1) "" else "s", sum(rows$point_type == "measured"),
                sum(rows$point_type == "extended"), sum(d$kind == "dropped"),
                if (state == "already there") "   (already there)" else if (state == "clash") "   DIFFERS" else "",
                if (length(known) > 0 && !st %in% known) "   (no such station in metadata)" else ""))
  }
  if (length(left_out) > 0) cat("\n  Left out: ", paste(left_out, collapse = ", "), "\n", sep = "")

  odd <- p[p$kind != "measured", ]
  if (nrow(odd) > 0) {
    cat("\n  Not measured, by section:\n")
    for (k in seq_len(nrow(odd))) {
      cat(sprintf("    %-11s section %d  %-5s %10.4f m out   %-8s\n", PROTO_STATIONS[[odd$site[k]]],
                  odd$rep[k], odd$bank[k], odd$dist[k], odd$kind[k]))
    }
  }

  if (any(vapply(plan, function(x) x$state == "clash", logical(1)))) {
    cat("\n  Stopped - a survey file already there differs from what the prototype gives.\n")
    cat("  Nothing was written.\n\n")
    return(invisible(FALSE))
  }
  todo <- Filter(function(x) x$state == "new", plan)
  raw_there <- file.exists(file.path(dir, PROTO_RAW))
  if (dry_run) {
    cat("\n  ", length(todo), " survey file(s) to write", if (!raw_there) ", and the raw file" else "",
        "\n\nDry run - nothing written. Add dry_run = FALSE to write them.\n\n", sep = "")
    return(invisible(TRUE))
  }

  if (!raw_there && !file.copy(from, file.path(dir, PROTO_RAW), copy.date = TRUE)) {
    stop("Could not copy gutsurveys.csv - nothing written", call. = FALSE)
  }
  for (x in todo) {
    ok <- write_cross_sections(x$rows, x$path)
    if (!isTRUE(ok)) stop(x$file, ": ", ok, call. = FALSE)
  }
  cat("\n  ✓ ", length(todo), " survey file(s) written", if (!raw_there) ", with prototype_gutsurveys.csv" else "",
      "\n    browse_cross_sections() to look at them\n\n", sep = "")
  invisible(TRUE)
}
