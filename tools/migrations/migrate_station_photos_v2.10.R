################################################################################
# migrate_station_photos_v2.10.R
#
# APPLIED: 2026-11-28, on both machines
#
# Moves the station photos out of the metadata, from
#
#     metadata/internal/station_photos/   to   photos/station_photos/
#
# so that no photo is in the folder that becomes the metadata's git
# repository: every clone would carry every photo forever. Like the archive,
# photos are only ever added to, so they stay with Box for now and go to
# Hugging Face with the archive.
#
# RUN ONCE ON EACH MACHINE. Unlike most migrations, this one is not finished
# when the data reaches the other machine through Box, for two reasons:
#
#   - each machine keeps its own datamap, which never syncs, and each needs
#     the new folder in it
#   - Box copies never delete, so the old folder would come back with every
#     pull. This migration clears it from Box as well
#
# Which machine goes first does not matter. On the first it moves the photos;
# on the second it finds them already arrived from Box, confirms each one is
# the same, and removes the old folder. Run again anywhere, it does nothing.
#
# What it does, in order:
#
#   1. Adds `station_photos` to this machine's datamap_engine.csv, pointing at
#      photos/station_photos under the data root - unless it is already there.
#      One row added; nothing else in the datamap changes
#   2. Moves every photo here from the old folder to the new one. A photo
#      already in the new folder with the same content is left as it is. A
#      photo of the same name with different content stops the migration,
#      with nothing written, so the two can be looked at
#   3. Deletes the old folder here, only once every photo in it has been
#      confirmed in the new one. Windows' Thumbs.db and desktop.ini go with it
#   4. On Box: brings down any photo only Box has (filed on the other machine
#      and not yet pulled), copies the new folder up, confirms every photo in
#      Box's old folder is in Box's new one, and only then deletes Box's old
#      folder
#
# The datamap is not backed up first: the one change is a row added, checked
# by reading it back. Photos are never deleted until their copies are
# confirmed by checksum.
#
# If Box cannot be reached, steps 1-3 still happen and it says so; running it
# again later finishes step 4.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/migrate_station_photos_v2.10.R"))
#   migrate_station_photos()                 # dry run: says what it would do
#   migrate_station_photos(dry_run = FALSE)  # does it
################################################################################

# Files Windows and macOS leave in a folder of pictures. Not photos: not
# moved, not counted, and deleted with the old folder
PHOTO_LITTER <- c("Thumbs.db", "desktop.ini", ".DS_Store")

migrate_station_photos <- function(dry_run = TRUE, box = TRUE) {

  root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (!nzchar(root)) stop("VI_FLO_DATA_ROOT is not set - run start.R first.", call. = FALSE)
  root <- sub("/+$", "", gsub("\\\\", "/", root))

  cat("\nStation photos -> photos/station_photos", if (dry_run) "  (dry run)", "\n\n", sep = "")

  #### 1. The datamap ####
  dm_path <- file.path(root, "datamap_engine.csv")
  dm <- utils::read.csv(dm_path, colClasses = "character", check.names = FALSE)
  have_row <- "station_photos" %in% dm$named_path
  if (have_row) {
    new_dir <- dm$absolute_path[dm$named_path == "station_photos"][1]
    cat("  Datamap:  already has station_photos -> ", new_dir, "\n", sep = "")
  } else {
    new_dir <- file.path(root, "photos", "station_photos")
    cat("  Datamap:  ", if (dry_run) "would add" else "adding",
        " station_photos -> ", new_dir, "\n", sep = "")
  }
  old_dir <- file.path(wds("meta_internal"), "station_photos")

  #### 2. What is in the old folder here ####
  old_files <- if (dir.exists(old_dir)) {
    list.files(old_dir, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  } else character(0)
  old_files <- old_files[!basename(old_files) %in% PHOTO_LITTER]

  plan <- data.frame(file = old_files, action = character(length(old_files)),
                     stringsAsFactors = FALSE)
  for (i in seq_along(old_files)) {
    from <- file.path(old_dir, old_files[i])
    to   <- file.path(new_dir, old_files[i])
    plan$action[i] <- if (!file.exists(to)) "move"
      else if (unname(tools::md5sum(from)) == unname(tools::md5sum(to))) "already there"
      else "CONFLICT"
  }

  if (!dir.exists(old_dir)) {
    cat("  Here:     no old folder - nothing to move\n")
  } else {
    cat("  Here:     ", sum(plan$action == "move"), " photo(s) to move, ",
        sum(plan$action == "already there"), " already in the new folder\n", sep = "")
  }

  conflicts <- plan$file[plan$action == "CONFLICT"]
  if (length(conflicts) > 0) {
    cat("\n  ! The same name with different content in both folders:\n")
    for (f in conflicts) cat("      ", f, "\n", sep = "")
    cat("\n  Nothing written. Compare the two copies, keep the right one in\n")
    cat("  ", new_dir, ",\n  delete the other, and run this again.\n\n", sep = "")
    return(invisible(FALSE))
  }

  #### What Box holds, for the plan ####
  rel_old <- path_relative_to(old_dir, root)
  rel_new <- path_relative_to(new_dir, root)
  box_old <- paste0(BOX_DATA_PATH, "/", rel_old)
  box_new <- paste0(BOX_DATA_PATH, "/", rel_new)
  box_state <- if (box) box_photo_listing(box_old) else list(reached = FALSE, reason = "not asked")

  if (!box) {
    cat("  Box:      not checked\n")
  } else if (!box_state$reached) {
    cat("  Box:      could not be checked - ", box_state$reason, "\n", sep = "")
  } else if (!box_state$exists) {
    cat("  Box:      no old folder - nothing to clear\n")
  } else {
    cat("  Box:      old folder holds ", length(box_state$files), " photo(s); ",
        if (dry_run) "would be" else "to be",
        " checked against the new folder, then deleted\n", sep = "")
  }

  if (dry_run) {
    cat("\nDry run - nothing written. migrate_station_photos(dry_run = FALSE) to do it.\n\n")
    return(invisible(plan))
  }

  #### 1. Write the datamap row ####
  if (!have_row) {
    add <- as.list(stats::setNames(rep("", ncol(dm)), names(dm)))
    add$named_path <- "station_photos"
    add$absolute_path <- new_dir
    if ("path" %in% names(dm)) add$path <- "photos/station_photos"
    if ("date_set" %in% names(dm)) add$date_set <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S")
    dm2 <- rbind(dm, as.data.frame(add, stringsAsFactors = FALSE, check.names = FALSE))
    tmp <- paste0(dm_path, ".tmp")
    utils::write.csv(dm2, tmp, row.names = FALSE)
    if (!file.rename(tmp, dm_path)) stop("Could not write ", dm_path, call. = FALSE)
    if (!identical(wds("station_photos"), new_dir)) {
      stop("The datamap did not read back with station_photos - nothing else done.", call. = FALSE)
    }
    cat("\n  ✓ Datamap: station_photos added\n")
  }
  dir.create(new_dir, recursive = TRUE, showWarnings = FALSE)

  #### 2. Move the photos here ####
  moved <- 0L
  for (f in plan$file[plan$action == "move"]) {
    from <- file.path(old_dir, f)
    to   <- file.path(new_dir, f)
    dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
    # The date kept: it is when the photo arrived, which the photo filer
    # ranks by, and what Box compares
    if (!file.copy(from, to, copy.date = TRUE)) stop("Could not copy ", f, " - nothing deleted.", call. = FALSE)
    if (unname(tools::md5sum(from)) != unname(tools::md5sum(to))) {
      stop("The copy of ", f, " does not match the original - nothing deleted.", call. = FALSE)
    }
    moved <- moved + 1L
  }
  if (dir.exists(old_dir)) cat("  ✓ Here: ", moved, " photo(s) copied and checked\n", sep = "")

  #### 3. Delete the old folder here, once every photo is confirmed ####
  if (dir.exists(old_dir)) {
    ok <- vapply(plan$file, function(f) {
      to <- file.path(new_dir, f)
      file.exists(to) &&
        unname(tools::md5sum(file.path(old_dir, f))) == unname(tools::md5sum(to))
    }, logical(1))
    if (!all(ok)) {
      stop("Not every photo is confirmed in the new folder - the old one is kept:\n  ",
           paste(plan$file[!ok], collapse = "\n  "), call. = FALSE)
    }
    unlink(old_dir, recursive = TRUE)
    if (dir.exists(old_dir)) stop("Could not delete ", old_dir, call. = FALSE)
    cat("  ✓ Here: old folder deleted\n")
  }

  #### 4. Box ####
  box_done <- FALSE
  if (box && box_state$reached) {
    box_done <- box_photo_move(box_old, box_new, new_dir, box_state$exists)
  } else if (box) {
    cat("  ! Box could not be reached - run this again later to clear Box's old folder\n")
  }

  #### Verify ####
  n_new <- length(setdiff(list.files(new_dir, recursive = TRUE, all.files = TRUE, no.. = TRUE),
                          PHOTO_LITTER))
  cat("\nChecked:\n")
  cat("  wds(\"station_photos\") -> ", wds("station_photos"), "\n", sep = "")
  cat("  photos in the new folder: ", n_new, "\n", sep = "")
  cat("  old folder here: ", if (dir.exists(old_dir)) "STILL PRESENT" else "gone", "\n", sep = "")
  if (box) cat("  old folder on Box: ", if (box_done) "gone" else "not cleared", "\n", sep = "")
  cat("\n")
  invisible(TRUE)
}


#' Runs rclone, returning its output and whether it succeeded
#'
#' @param args Character vector
#' @param timeout Numeric seconds
#' @return List: ok, out
photo_rclone <- function(args, timeout = 600) {
  out <- tryCatch(
    suppressWarnings(system2("rclone", args, stdout = TRUE, stderr = TRUE, timeout = timeout)),
    error = function(e) NULL)
  if (is.null(out)) return(list(ok = FALSE, out = "rclone could not be run"))
  status <- attr(out, "status")
  list(ok = is.null(status) || status == 0, out = out)
}


#' What Box's old photo folder holds
#'
#' A folder that is not there is an answer, not a failure: rclone says
#' "directory not found", which is told apart from not reaching Box at all.
#'
#' @param box_old Character. rclone address of the old folder
#' @return List: reached, exists, files, reason
box_photo_listing <- function(box_old) {
  r <- photo_rclone(c("lsf", shQuote(box_old), "--files-only", "-R"), timeout = 120)
  if (r$ok) {
    files <- r$out[nzchar(r$out)]
    return(list(reached = TRUE, exists = TRUE,
                files = files[!basename(files) %in% PHOTO_LITTER], reason = ""))
  }
  if (any(grepl("directory not found", r$out, ignore.case = TRUE))) {
    return(list(reached = TRUE, exists = FALSE, files = character(0), reason = ""))
  }
  list(reached = FALSE, exists = NA, files = character(0),
       reason = paste(utils::tail(r$out, 1), collapse = " "))
}


#' Brings Box into line: the new folder up, the old one checked and cleared
#'
#' @param box_old,box_new Character. rclone addresses
#' @param new_dir Character. The new folder here
#' @param old_exists Logical. Whether Box has the old folder
#' @return TRUE when Box's old folder is gone
box_photo_move <- function(box_old, box_new, new_dir, old_exists) {
  excl <- unlist(lapply(PHOTO_LITTER, function(p) c("--exclude", shQuote(p))))
  step <- function(what, args) {
    r <- photo_rclone(args)
    if (!r$ok) {
      cat("  ! Box: ", what, " failed - Box's old folder is kept. rclone said:\n", sep = "")
      for (l in utils::tail(r$out, 5)) cat("      ", l, "\n", sep = "")
      cat("    Run this again once it is sorted out.\n")
    }
    r$ok
  }

  # Anything only Box has - a photo filed on the other machine, not yet
  # pulled here - comes down first, so deleting Box's old folder loses nothing
  if (old_exists) {
    if (!step("bringing down photos only Box has",
              c("copy", shQuote(box_old), shQuote(new_dir), "--ignore-existing", excl))) return(FALSE)
  }
  if (!step("copying the new folder up",
            c("copy", shQuote(new_dir), shQuote(box_new), "--ignore-existing", excl))) return(FALSE)
  if (!step("checking the new folder on Box against this one",
            c("check", shQuote(new_dir), shQuote(box_new), "--one-way", excl))) return(FALSE)
  cat("  ✓ Box: new folder holds every photo here\n")

  if (!old_exists) {
    cat("  ✓ Box: no old folder to clear\n")
    return(TRUE)
  }
  if (!step("checking every photo in Box's old folder is in its new one",
            c("check", shQuote(box_old), shQuote(box_new), "--one-way", excl))) return(FALSE)
  if (!step("deleting Box's old folder", c("purge", shQuote(box_old)))) return(FALSE)
  cat("  ✓ Box: old folder deleted\n")
  TRUE
}
