################################################################################
# moved_files_functions.R - carrying moves, renames and deletions across Box
#
# Unused since v2.12: Box stopped, and git carries moves, renames and
# deletions itself. Kept until v3 removes Box's code. What it did:
#
# The data root reaches Box and the other machine by `rclone copy`, which only
# ever adds: it cannot carry a deletion, so a file moved or renamed on one
# machine comes back at its old path with the next pull, from either side.
# That is safe for an archive that only grows, and the archive is meant to.
# Where something must move - a reorganized folder, an export renamed once it
# is read - the move is recorded in data/moved_files.csv, one row per old
# path, and apply_moved_files() clears the old copies: here, and on Box.
#
# It acts on nothing but what is recorded, and on a recorded file only when
# its bytes are what the record says - and, for a move, only when the same
# bytes are at the new path, here or on Box. A copy someone made on purpose
# has no row; a file at an old path with other content is reported and left.
# So it runs unasked: in the weekly job, before its pull and push, and in the
# sync tool, after it pulls or pushes.
################################################################################

MOVED_FILES_COLUMNS <- c("old_path", "new_path", "sha1", "moved_on", "by")

#' The record of moved files
moved_files_path <- function() file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "data", "moved_files.csv")

#' The recorded moves
#'
#' @param path Character
#' @return Data frame with MOVED_FILES_COLUMNS; new_path blank for a deletion
read_moved_files <- function(path = moved_files_path()) {
  if (!file.exists(path)) {
    return(as.data.frame(setNames(replicate(5, character(0), simplify = FALSE), MOVED_FILES_COLUMNS)))
  }
  x <- utils::read.csv(path, stringsAsFactors = FALSE, colClasses = "character", na.strings = "")
  x$new_path[is.na(x$new_path)] <- ""
  x$sha1 <- tolower(x$sha1)
  x
}

#' The SHA-1 of every file in one folder, from rclone
#'
#' rclone, so that Box and this machine are hashed the same way.
#'
#' @param dir Character. A local folder or an rclone remote path
#' @return Named character vector, file name -> sha1; empty if the folder is
#'   not there; NULL if it could not be listed
rclone_sha1s <- function(dir) {
  out <- tryCatch(suppressWarnings(system2(
    "rclone", c("lsjson", "--hash", "--hash-type", "sha1", "--files-only", shQuote(dir)),
    stdout = TRUE, stderr = TRUE, timeout = 300)), error = function(e) NULL)
  if (is.null(out)) return(NULL)
  status <- attr(out, "status")
  if (!is.null(status) && status != 0) {
    if (any(grepl("directory not found|not found", out, ignore.case = TRUE))) return(character(0))
    return(NULL)
  }
  j <- tryCatch(jsonlite::fromJSON(paste(out[!grepl("^\\d{4}/\\d{2}/\\d{2} ", out)], collapse = "")),
                error = function(e) NULL)
  if (is.null(j) || length(j) == 0 || NROW(j) == 0) return(character(0))
  h <- if (is.data.frame(j$Hashes)) j$Hashes$sha1 else vapply(j$Hashes, function(x) if (is.null(x$sha1)) NA_character_ else x$sha1, "")
  setNames(tolower(h), j$Name)
}

#' Clears the old copies of recorded moves, here and on Box
#'
#' @param root Character. The data root
#' @param remote Character. Box's copy of the data root, or NULL to leave Box
#' @param dry_run Logical. Say what would go, change nothing
#' @param quiet Logical. Say nothing when there is nothing to do
#' @param moves Data frame, the record; read from data/moved_files.csv
#' @return Invisibly, a list: here, box (paths cleared), left (paths found
#'   but not cleared, with why), box_checked (FALSE if Box could not be listed)
apply_moved_files <- function(root = Sys.getenv("VI_FLO_DATA_ROOT"), remote = BOX_DATA_PATH,
                              dry_run = FALSE, quiet = FALSE, moves = read_moved_files()) {
  out <- list(here = character(0), box = character(0), left = character(0), box_checked = !is.null(remote))
  if (nrow(moves) == 0 || !nzchar(root)) return(invisible(out))

  dirs <- unique(dirname(c(moves$old_path, moves$new_path[nzchar(moves$new_path)])))
  here <- list(); box <- list()
  for (d in dirs) {
    local_dir <- file.path(root, d)
    here[[d]] <- if (dir.exists(local_dir)) rclone_sha1s(local_dir) else character(0)
    if (is.null(here[[d]])) here[[d]] <- character(0)
    if (!is.null(remote) && out$box_checked) {
      b <- rclone_sha1s(paste0(remote, "/", d))
      if (is.null(b)) out$box_checked <- FALSE else box[[d]] <- b
    }
  }
  hash_at <- function(listing, p) {
    h <- listing[[dirname(p)]][basename(p)]
    if (length(h) == 0 || is.na(h)) NA_character_ else unname(h)
  }

  for (k in seq_len(nrow(moves))) {
    m <- moves[k, ]
    kept <- !nzchar(m$new_path) ||
      identical(hash_at(here, m$new_path), m$sha1) ||
      (out$box_checked && identical(hash_at(box, m$new_path), m$sha1))
    for (side in c("here", "box")) {
      if (side == "box" && !out$box_checked) next
      h <- hash_at(if (side == "here") here else box, m$old_path)
      if (is.na(h)) next
      if (h != m$sha1) {
        out$left <- c(out$left, paste0(m$old_path, " (", side, "): other content than recorded"))
        next
      }
      if (!kept) {
        out$left <- c(out$left, paste0(m$old_path, " (", side, "): its new copy not found yet"))
        next
      }
      if (!dry_run) {
        ok <- if (side == "here") file.remove(file.path(root, m$old_path)) else {
          r <- suppressWarnings(system2("rclone", c("deletefile", shQuote(paste0(remote, "/", m$old_path))),
                                        stdout = TRUE, stderr = TRUE, timeout = 120))
          is.null(attr(r, "status")) || attr(r, "status") == 0
        }
        if (!isTRUE(ok)) { out$left <- c(out$left, paste0(m$old_path, " (", side, "): could not delete")); next }
      }
      out[[side]] <- c(out[[side]], m$old_path)
      # The listing is updated, so a second row for the same path does not act twice
      if (side == "here") here[[dirname(m$old_path)]] <- here[[dirname(m$old_path)]][names(here[[dirname(m$old_path)]]) != basename(m$old_path)]
      else box[[dirname(m$old_path)]] <- box[[dirname(m$old_path)]][names(box[[dirname(m$old_path)]]) != basename(m$old_path)]
    }
  }

  # A folder emptied by its deletions goes too, here and on Box, and its
  # parents as they empty - never one of the data root's named folders
  if (!dry_run) out$folders <- clear_emptied_folders(c(out$here, out$box), root, remote)

  n <- length(out$here) + length(out$box)
  if (!quiet || n > 0 || length(out$left) > 0 || (!is.null(remote) && !out$box_checked)) {
    verb <- if (dry_run) "would clear" else "cleared"
    cat("  Moved files: ", verb, " ", length(out$here), " old cop", if (length(out$here) == 1) "y" else "ies",
        " here", if (!is.null(remote)) paste0(", ", length(out$box), " on Box") else "", "\n", sep = "")
    for (p in unique(c(out$here, out$box))) cat("    ", p, "\n", sep = "")
    if (!is.null(remote) && !out$box_checked) cat("  ! Box could not be listed - its old copies are left for next time\n")
    for (l in out$left) cat("  ! left: ", l, "\n", sep = "")
  }
  invisible(out)
}

#' Removes the folders that recorded deletions left empty
#'
#' Deepest first, walking up while each is empty. Never the data root, nor a
#' folder the datamap names or holds one - those stand empty on purpose.
#'
#' @param cleared Character. Paths cleared, relative to the data root
#' @param root,remote As apply_moved_files()
#' @return Character. The folders removed
clear_emptied_folders <- function(cleared, root, remote = NULL) {
  if (length(cleared) == 0) return(character(0))
  named <- tryCatch(utils::read.csv(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "data",
                                              "default_datamap.csv"), stringsAsFactors = FALSE)$path,
                    error = function(e) character(0))
  keep <- unique(unlist(lapply(named, function(p) {
    parts <- strsplit(p, "/", fixed = TRUE)[[1]]
    vapply(seq_along(parts), function(i) paste(parts[1:i], collapse = "/"), "")
  })))
  ups <- unique(unlist(lapply(unique(dirname(cleared)), function(d) {
    out <- character(0)
    while (!d %in% c(".", "", keep)) { out <- c(out, d); d <- dirname(d) }
    out
  })))
  ups <- ups[order(-nchar(ups))]
  removed <- character(0)
  for (d in ups) {
    local <- file.path(root, d)
    if (dir.exists(local) && length(list.files(local, all.files = TRUE, no.. = TRUE)) == 0) {
      if (unlink(local, recursive = TRUE) == 0) removed <- c(removed, d)   # empty, checked
    }
    if (!is.null(remote)) {
      # Refused by rclone when the folder still holds anything, which is the point
      r <- tryCatch(suppressWarnings(system2("rclone", c("rmdir", shQuote(paste0(remote, "/", d))),
                                             stdout = TRUE, stderr = TRUE, timeout = 60)),
                    error = function(e) structure("", status = 1L))
      if (is.null(attr(r, "status"))) removed <- c(removed, d)
    }
  }
  unique(removed)
}


#' Records files deleted on purpose
#'
#' Read before they go: each file's SHA-1, and a row with no new path in
#' data/moved_files.csv. Delete them after; commit the engine, and the next
#' sync or job clears Box's copies and the other machine's.
#'
#' @param files Character. Paths relative to the data root, present here
#' @param by Character. Who or what deleted them
#' @param path Character. The record
#' @return Invisibly, the rows added
record_deleted_files <- function(files, by = "by hand", path = moved_files_path()) {
  root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (length(files) == 0) return(invisible(read_moved_files(path)[0, ]))
  absent <- files[!file.exists(file.path(root, files))]
  if (length(absent) > 0) stop("Not found here: ", paste(absent, collapse = ", "), call. = FALSE)
  sums <- unlist(lapply(unique(dirname(files)), function(d) {
    h <- rclone_sha1s(file.path(root, d))
    if (is.null(h)) stop("Could not read the SHA-1s in ", d, " - is rclone installed?", call. = FALSE)
    setNames(h, file.path(d, names(h)))
  }))
  h <- unname(sums[files])
  if (anyNA(h)) stop("No SHA-1 for: ", paste(files[is.na(h)], collapse = ", "), call. = FALSE)
  moves <- read_moved_files(path)
  new <- !paste(files, h) %in% paste(moves$old_path, moves$sha1)
  rows <- data.frame(old_path = files[new], new_path = rep("", sum(new)), sha1 = h[new],
                     moved_on = rep(format(Sys.Date()), sum(new)), by = rep(by, sum(new)),
                     stringsAsFactors = FALSE)
  if (nrow(rows) > 0) utils::write.csv(rbind(moves, rows), path, row.names = FALSE, na = "")
  invisible(rows)
}


#' Records a move made by hand
#'
#' For a file renamed or moved in the data root outside a migration - a
#' photo's name corrected, say. The new file must be here; its SHA-1 is read
#' from it, and a row added to data/moved_files.csv, to commit with the
#' engine. The old copies, on Box and on the other machine, are then cleared
#' by the next sync, job or apply_moved_files().
#'
#' @param old,new Character. Paths relative to the data root
#' @param by Character. Who or what moved it
#' @param path Character. The record
#' @return Invisibly TRUE, or stops saying why not
record_moved_file <- function(old, new, by = "by hand", path = moved_files_path()) {
  root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (identical(old, new)) stop("The old and new paths are the same", call. = FALSE)
  if (!file.exists(file.path(root, new))) stop("Not found here: ", new, call. = FALSE)
  h <- rclone_sha1s(dirname(file.path(root, new)))
  h <- if (is.null(h)) NA else unname(h[basename(new)])
  if (is.na(h)) stop("Could not read the SHA-1 of ", new, " - is rclone installed?", call. = FALSE)
  moves <- read_moved_files(path)
  if (any(moves$old_path == old & moves$sha1 == h)) {
    cat("  Already recorded: ", old, "\n", sep = "")
    return(invisible(TRUE))
  }
  row <- data.frame(old_path = old, new_path = new, sha1 = h, moved_on = format(Sys.Date()),
                    by = by, stringsAsFactors = FALSE)
  utils::write.csv(rbind(moves, row), path, row.names = FALSE, na = "")
  cat("  ✓ Recorded: ", old, " -> ", new, "\n    Commit the engine to carry it to the other machine\n", sep = "")
  invisible(TRUE)
}
