################################################################################
# tidy_gut_surveys_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop; the desktop's old copies are cleared by
#          data/moved_files.csv
#
# Tidies the gut survey folder, in three parts:
#
# 1. Splits it in two, by what was surveyed:
#
#      internal/discrete/surveys/gut_surveys/slope/            falls and reaches
#      internal/discrete/surveys/gut_surveys/cross_sections/   cross sections
#
#    Every file sitting directly in gut_surveys/ moves into one of them: a file
#    with "cross_section" in its name, in any case, to cross_sections/; every
#    other to slope/. Folders already inside gut_surveys/ are left alone.
#
# 2. Gives October 2026's laser surveys the standard name,
#    <station>_<quantity>_<instrument>_<YYYYMMDD>, as the other survey files
#    have. A laser pair survey measures fall and reach from the same shots,
#    so its quantity is `slope`. RB C's traverse keeps its letter, as the
#    tertiary's photos do. The surveys.csv rows drawn from them name their
#    file in `notes`; those notes are given the new names, and which shots
#    pair - the one thing about each survey not already written down. Only
#    `notes` changes, and only on those rows.
#
# 3. Deletes laser_surveys_2026-10.R, the script that derived those rows from
#    the files. What it held is now in the rows' notes and, for the method, in
#    data/DATA_DICTIONARY.md under surveys.csv.
#
# Run on the laptop, 29 November 2026. Its moves are recorded in
# data/moved_files.csv, so the weekly job and the sync tool clear the old
# copies on the desktop and on Box: the desktop needs to run nothing. Run
# again anywhere, it does nothing.
#
# A file is never deleted until its copy is confirmed by checksum. A file of
# the same name already in place with different content stops the migration
# with nothing changed, so the two can be looked at.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/tidy_gut_surveys_v2.10.R"))
#   tidy_gut_surveys()                 # dry run: says what it would do
#   tidy_gut_surveys(dry_run = FALSE)  # does it
################################################################################

GUT_RENAMES <- c(
  "bta2_hydro_reachlength_trupulse_2026-10-14.txt"   = "bta2_hydro_reach_trupulse_20261014.txt",
  "dor2_hydro_slope_survey_trupulse_2026-10-27.txt"  = "dor2_hydro_slope_trupulse_20261027.txt",
  "tr1_hydro_slope_survey_trupulse_2026-10-27.txt"   = "tr1_hydro_slope_trupulse_20261027.txt",
  "fb2_hydro_slope_survey_trupulse_2026-10-28.txt"   = "fb2_hydro_slope_trupulse_20261028.txt",
  "rb2_hydro_slope_survey_trupulse_2026-10-28.txt"   = "rb2_hydro_slope_trupulse_20261028.txt",
  "rb2_hydro_C_slope_survey_trupulse_2026-10-28.txt" = "rb2_hydro_c_slope_trupulse_20261028.txt"
)

# Which shots each survey paired, upstream rebar first, from the script
GUT_SHOTS <- c(
  "dor2_hydro_slope_trupulse_20261027.txt"  = "shots 1-2 and 4-3",
  "tr1_hydro_slope_trupulse_20261027.txt"   = "shots 1-2 and 4-3",
  "fb2_hydro_slope_trupulse_20261028.txt"   = "shots 2-1 and 3-4",
  "rb2_hydro_slope_trupulse_20261028.txt"   = "shots 1-2 and 4-3",
  "rb2_hydro_c_slope_trupulse_20261028.txt" = "legs 1-2, 3-4 out and 5-6, 7-8 back"
)

GUT_SCRIPT <- "laser_surveys_2026-10.R"

#' Which of the two folders a file belongs in
#'
#' @param name Character. File names
#' @return Character. "cross_sections" or "slope"
gut_survey_kind <- function(name) {
  ifelse(grepl("cross_section", name, ignore.case = TRUE), "cross_sections", "slope")
}

#' A survey row's notes with its file's new name and its shots
#'
#' "<old name>; rest" becomes "<new name>, <shots>; rest". Notes naming none
#' of the old files are returned as they are.
#'
#' @param notes Character
#' @return Character
gut_survey_notes <- function(notes) {
  for (old in names(GUT_RENAMES)) {
    new <- GUT_RENAMES[[old]]
    with_shots <- if (new %in% names(GUT_SHOTS)) paste0(new, ", ", GUT_SHOTS[[new]]) else new
    notes <- gsub(old, with_shots, notes, fixed = TRUE)
  }
  notes
}

#' Moves one file, confirmed by checksum; never over a different file
#'
#' @return "moved", "same" (already there; old copy removed) or "clash"
gut_move <- function(from, to, dry_run) {
  if (file.exists(to)) {
    same <- unname(tools::md5sum(from)) == unname(tools::md5sum(to))
    if (!same) return("clash")
    if (!dry_run) unlink(from)
    return("same")
  }
  if (!dry_run) {
    dir.create(dirname(to), showWarnings = FALSE)
    if (!file.copy(from, to, copy.date = TRUE)) stop("Could not copy ", basename(from), call. = FALSE)
    if (unname(tools::md5sum(from)) != unname(tools::md5sum(to))) {
      unlink(to)
      stop("The copy of ", basename(from), " did not match - nothing deleted", call. = FALSE)
    }
    unlink(from)
  }
  "moved"
}

tidy_gut_surveys <- function(dry_run = TRUE) {
  if (!nzchar(Sys.getenv("VI_FLO_DATA_ROOT"))) {
    stop("VI_FLO_DATA_ROOT is not set - run start.R first.", call. = FALSE)
  }
  base <- file.path(wds("discrete"), "surveys", "gut_surveys")
  cat("\nTidying the gut survey folder", if (dry_run) "  (dry run)", "\n", sep = "")
  if (!dir.exists(base)) {
    cat("\n  No gut_surveys folder here - nothing to do.\n\n")
    return(invisible(TRUE))
  }

  # Every planned move, from where each file is now to where it ends up: a
  # loose file goes to its folder under its final name; one already in slope/
  # under an old name is renamed in place. The script is deleted, not moved
  loose <- list.files(base, no.. = TRUE)
  loose <- loose[!dir.exists(file.path(base, loose))]
  in_slope <- intersect(names(GUT_RENAMES), list.files(file.path(base, "slope")))
  final <- function(n) ifelse(n %in% names(GUT_RENAMES), GUT_RENAMES[n], n)
  plan <- rbind(
    data.frame(from = file.path(base, loose), name = loose, stringsAsFactors = FALSE),
    data.frame(from = file.path(base, "slope", in_slope), name = in_slope, stringsAsFactors = FALSE))
  script <- c(file.path(base, GUT_SCRIPT), file.path(base, "slope", GUT_SCRIPT))
  script <- script[file.exists(script)]
  plan <- plan[!plan$from %in% script, ]
  plan$to <- file.path(base, gut_survey_kind(plan$name), final(plan$name))

  # Clashes first, so nothing changes if any file is in the way
  clash <- vapply(seq_len(nrow(plan)), function(k) {
    file.exists(plan$to[k]) &&
      unname(tools::md5sum(plan$from[k])) != unname(tools::md5sum(plan$to[k]))
  }, logical(1))
  if (any(clash)) {
    cat("\n  Stopped - already in place with different content:\n")
    for (k in which(clash)) cat("    ", sub(paste0(base, "/"), "", plan$to[k], fixed = TRUE), "\n", sep = "")
    cat("\n  Nothing was changed. Compare each pair, keep the right one, and run it again.\n\n")
    return(invisible(FALSE))
  }

  #### 1 and 2: files ####
  cat("\n  Files\n")
  if (nrow(plan) == 0 && length(script) == 0) cat("    nothing to move or rename - already tidy\n")
  status <- character(0)
  for (k in order(plan$to)) {
    rel_from <- sub(paste0(base, "/"), "", plan$from[k], fixed = TRUE)
    rel_to <- sub(paste0(base, "/"), "", plan$to[k], fixed = TRUE)
    st <- gut_move(plan$from[k], plan$to[k], dry_run)
    status <- c(status, st)
    cat(sprintf("    %s\n      -> %s%s\n", rel_from, rel_to,
                if (st == "same") "   (already there, the same - old copy removed)" else ""))
  }
  for (f in script) {
    cat("    ", sub(paste0(base, "/"), "", f, fixed = TRUE), "\n      -> deleted\n", sep = "")
    if (!dry_run) unlink(f)
  }

  #### 2: the notes ####
  cat("\n  surveys.csv notes\n")
  s <- read_table("surveys", remember = FALSE)
  new_notes <- gut_survey_notes(s$notes)
  hit <- which(!is.na(s$notes) & new_notes != s$notes)
  if (length(hit) == 0) {
    cat("    none name the old files - already done\n")
  } else {
    for (k in hit) {
      cat("    ", s$station_id[k], " ", s$quantity[k], "\n      was: ", s$notes[k],
          "\n      now: ", new_notes[k], "\n", sep = "")
    }
    if (!dry_run) {
      s$notes[hit] <- new_notes[hit]
      ok <- write_table("surveys", s, intent = "re-naming the survey files cited in notes")
      if (!isTRUE(ok)) {
        cat("\n  The notes could not be saved - the files have been tidied; run it again\n\n")
        return(invisible(FALSE))
      }
    }
  }

  if (dry_run) {
    cat("\n  ", nrow(plan), " file(s) to move or rename, ", length(script), " to delete, ",
        length(hit), " note(s) to update",
        "\n\nDry run - nothing changed. tidy_gut_surveys(dry_run = FALSE) to do it.\n\n", sep = "")
    return(invisible(TRUE))
  }
  cat("\n  ✓ ", sum(status == "moved"), " moved or renamed, ", sum(status == "same"),
      " already there, ", length(script), " deleted, ", length(hit), " note(s) updated\n\n", sep = "")
  invisible(TRUE)
}
