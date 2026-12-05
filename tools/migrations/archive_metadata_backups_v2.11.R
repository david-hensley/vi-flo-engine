################################################################################
# archive_metadata_backups_v2.11.R
#
# APPLIED: 2026-12-05, on the laptop - 194 backups zipped, 258 snapshot files cleared
#
# Until the metadata moved into git, the data layer kept a copy of each table
# before a session first changed it, in metadata/internal/backups/. Git keeps
# that history now, and v2.11 stops writing them. This puts the ones there
# are into one zip, backup/metadata_backups_before_git.zip, and deletes the
# folder - so metadata/internal/ holds the git repository and nothing else.
#
# It also clears what backup/ held before: the snapshot of metadata/internal/
# from 20 November 2026, left by the savepoints v2.9 retired. Its own backups/,
# which may reach back further than this machine's, go into the zip first;
# the rest is deleted. Those files are recorded in data/moved_files.csv as they go, so the job and the sync tool
# clear Box's copies and the other machine's. Commit the engine afterwards.
#
# RUN ONCE, on the laptop. Box carried the backups folder until each machine
# moved to git, so the desktop's set is the same but for its last few days,
# which git holds anyway: its folder is left as it is - git ignores it, and
# nothing writes to it any more - to be deleted by hand whenever convenient.
# Run on a second machine, it adds only what the zip lacks.
#
# Needs the zip package: install.packages("zip") if it says so.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/archive_metadata_backups_v2.11.R"))
#   archive_metadata_backups()                  # dry run
#   archive_metadata_backups(dry_run = FALSE)   # does it
################################################################################

BACKUP_ARCHIVE_NAME <- "metadata_backups_before_git.zip"

archive_metadata_backups <- function(dry_run = TRUE, moves_path = moved_files_path()) {
  root    <- normalizePath(Sys.getenv("VI_FLO_DATA_ROOT"), winslash = "/")
  src     <- file.path(metadata_repo(), "backups")
  out_dir <- tryCatch(wds("backup"), error = function(e) NULL)
  if (is.null(out_dir)) stop("This machine's datamap has no 'backup' folder", call. = FALSE)
  out_dir <- normalizePath(out_dir, winslash = "/", mustWork = FALSE)
  zipfile <- file.path(out_dir, BACKUP_ARCHIVE_NAME)
  rel_out <- substring(out_dir, nchar(root) + 2)

  #### What there is ####
  backups <- if (dir.exists(src)) list.files(src, all.files = TRUE, no.. = TRUE) else character(0)
  backups <- backups[!dir.exists(file.path(src, backups))]
  if (!requireNamespace("zip", quietly = TRUE)) {
    stop("The zip package is needed: install.packages(\"zip\"), then run this again", call. = FALSE)
  }
  in_zip <- if (file.exists(zipfile)) zip::zip_list(zipfile)$filename else character(0)
  to_add <- setdiff(backups, in_zip)

  old <- if (dir.exists(out_dir)) list.files(out_dir, recursive = TRUE, all.files = TRUE) else character(0)
  old <- setdiff(old, BACKUP_ARCHIVE_NAME)
  # The snapshot's own backups/ goes back further than this machine's folder
  # may: into the zip with the rest, under the same flat names, before the
  # snapshot is deleted. A name already there is the same moment's copy
  snap_backups <- old[grepl("(^|/)backups/[^/]+\\.csv$", old)]
  snap_add <- snap_backups[!basename(snap_backups) %in% c(in_zip, backups)]
  snap_add <- snap_add[!duplicated(basename(snap_add))]

  cat("\nBackups in ", src, ":\n", sep = "")
  cat("  ", length(backups), " file", if (length(backups) != 1) "s", ", ", length(to_add),
      " not yet in ", BACKUP_ARCHIVE_NAME, if (length(in_zip)) paste0(" (which has ", length(in_zip), ")"),
      "\n", sep = "")
  if (length(backups) > 0) cat("  then the folder is deleted\n")
  cat("\nThe old snapshot in ", out_dir, ": ", length(old), " file", if (length(old) != 1) "s",
      if (length(old)) " to delete, recorded in data/moved_files.csv", "\n", sep = "")
  if (length(snap_backups) > 0) {
    cat("  of them ", length(snap_backups), " backup", if (length(snap_backups) != 1) "s",
        ", ", length(snap_add), " not otherwise kept - added to the zip first\n", sep = "")
  }
  for (f in head(old, 10)) cat("  ", f, "\n", sep = "")
  if (length(old) > 10) cat("  ... and ", length(old) - 10, " more\n", sep = "")

  if (length(backups) == 0 && length(old) == 0) {
    cat("\nNothing to do.\n")
    return(invisible(FALSE))
  }
  if (dry_run) {
    cat("\nDry run - nothing changed.\n")
    return(invisible(FALSE))
  }

  #### The zip, checked before anything is deleted ####
  # Flat: every backup under its own name, wherever it was found
  adding <- c(file.path(src, to_add), file.path(out_dir, snap_add))
  if (length(adding) > 0) {
    dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
    if (file.exists(zipfile)) {
      zip::zip_append(zipfile, adding, mode = "cherry-pick")
    } else {
      zip::zip(zipfile, adding, mode = "cherry-pick")
    }
  }
  if (length(snap_add) > 0 && !all(basename(snap_add) %in% zip::zip_list(zipfile)$filename)) {
    stop("The zip does not hold the snapshot's backups - nothing deleted", call. = FALSE)
  }
  if (length(backups) > 0) {
    if (!all(backups %in% zip::zip_list(zipfile)$filename)) {
      stop("The zip does not hold every backup - nothing deleted", call. = FALSE)
    }
    unlink(src, recursive = TRUE)
    cat("\n✓ ", length(to_add), " backup", if (length(to_add) != 1) "s", " added to ",
        BACKUP_ARCHIVE_NAME, "; ", src, " deleted\n", sep = "")
  }

  #### The old snapshot ####
  if (length(old) > 0) {
    rel <- file.path(rel_out, old)
    record_deleted_files(rel, by = "archive_metadata_backups_v2.11.R", path = moves_path)
    file.remove(file.path(out_dir, old))
    clear_emptied_folders(rel, root, remote = NULL)
    cat("✓ ", length(old), " old snapshot file", if (length(old) != 1) "s",
        " deleted and recorded in data/moved_files.csv\n", sep = "")
    cat("\nCommit the engine with Box upload ticked: the record clears the old\n")
    cat("snapshot from Box and the other machine, and the zip reaches Box.\n")
  } else {
    cat("\nPush with the sync tool, so the zip reaches Box.\n")
  }
  invisible(TRUE)
}
