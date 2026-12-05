################################################################################
# device_folders_v2.11.R
#
# APPLIED: not yet
#
# Moves each Product 1 file into its device's own folder -
#   internal/device-data/zentra/z6-12885_..._raw.rds
#   -> internal/device-data/zentra/z6-12885/z6-12885_..._raw.rds
# and the same under hobo/ - and rewrites download_log.csv's paths to match.
# backfill/ and shuttle_readouts/ stay as they are.
#
# Every question asked of Product 1 is about one device, and Hugging Face
# allows no more than 10,000 files in a folder; see device_data_dir().
#
# RUN ONCE, on the laptop, AFTER v2.11 is tagged - it checks, and refuses
# before. v2.10's job reads only the top of zentra/, finds nothing there once
# the files have moved, and would download every logger's whole history
# again. v2.11 reads both layouts. Run it BEFORE the data moves to Hugging
# Face, so the datasets' history begins with the folders as they will stay.
#
# Each move is recorded in data/moved_files.csv: until Box stops carrying the
# data, the job and the sync tool clear the old copies from Box and from the
# desktop. The metadata is committed after.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/device_folders_v2.11.R"))
#   move_device_files()                  # dry run
#   move_device_files(dry_run = FALSE)   # does it
#   Then commit the engine with Box upload ticked.
################################################################################

move_device_files <- function(dry_run = TRUE, moves_path = moved_files_path(), check_release = TRUE) {

  #### Only once the job reads the folders ####
  if (check_release) {
    repo <- Sys.getenv("VI_FLO_ENGINE_ROOT")
    release_git(c("fetch", "--quiet", "--tags", "origin"), repo, timeout = 60)
    newest <- local_newest_release(repo)
    code <- if (is.null(newest)) list(ok = FALSE) else
      release_git(c("show", paste0(newest$tag, ":code/functions/file_naming_functions.R")), repo)
    if (!isTRUE(code$ok) || !any(grepl("^device_data_dir <- function", code$out))) {
      stop("The newest release", if (!is.null(newest)) paste0(", ", newest$tag, ","),
           " does not read the device folders yet.\n",
           "  Tag v2.11 first, then run this. Nothing was changed.", call. = FALSE)
    }
  }

  #### What moves ####
  root <- normalizePath(Sys.getenv("VI_FLO_DATA_ROOT"), winslash = "/")
  plan <- do.call(rbind, lapply(c("device_zentra", "device_hobo"), function(k) {
    base <- wds(k)
    f <- list.files(base, pattern = "_raw\\.[A-Za-z0-9]+$")
    f <- f[!dir.exists(file.path(base, f))]
    if (length(f) == 0) return(NULL)
    sn <- vapply(f, function(x) {
      p <- parse_raw_filename(x)
      if (is.null(p) || is.na(p$device_serial)) NA_character_ else p$device_serial
    }, "", USE.NAMES = FALSE)
    data.frame(from = file.path(base, f), to = file.path(base, sn, f), serial = sn,
               stringsAsFactors = FALSE)
  }))
  if (is.null(plan)) plan <- data.frame(from = character(0), to = character(0), serial = character(0))
  unknown <- plan[is.na(plan$serial), , drop = FALSE]
  plan <- plan[!is.na(plan$serial), , drop = FALSE]
  rel <- function(p) substring(normalizePath(p, winslash = "/", mustWork = FALSE), nchar(root) + 2)

  log <- read_table("download_log")
  log_hits <- log$filepath %in% rel(plan$from)
  clash <- plan$to[file.exists(plan$to)]

  cat("\n", nrow(plan), " file", if (nrow(plan) != 1) "s", " to move, into ",
      length(unique(plan$serial)), " device folders\n", sep = "")
  for (s in head(sort(unique(plan$serial)), 12)) {
    cat("  ", s, "/  ", sum(plan$serial == s), " file", if (sum(plan$serial == s) != 1) "s", "\n", sep = "")
  }
  if (length(unique(plan$serial)) > 12) cat("  ... and ", length(unique(plan$serial)) - 12, " more devices\n", sep = "")
  cat(sum(log_hits), " download log row", if (sum(log_hits) != 1) "s", " to point at the new paths\n", sep = "")
  if (nrow(unknown) > 0) {
    cat("\n", nrow(unknown), " file(s) whose name gives no device - left where they are:\n", sep = "")
    for (f in unknown$from) cat("  ", basename(f), "\n", sep = "")
  }
  if (length(clash) > 0) {
    cat("\n! ", length(clash), " already exist in a device folder - nothing will be moved:\n", sep = "")
    for (f in head(clash, 10)) cat("  ", rel(f), "\n", sep = "")
    return(invisible(FALSE))
  }
  if (nrow(plan) == 0) {
    cat("\nNothing to do.\n")
    return(invisible(FALSE))
  }
  if (dry_run) {
    cat("\nDry run - nothing changed.\n")
    return(invisible(FALSE))
  }

  #### Start from a commit ####
  if (metadata_in_git()) commit_metadata("Uncommitted metadata, before the device folders")

  #### Move, each checked ####
  for (d in unique(dirname(plan$to))) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  moved <- logical(nrow(plan))
  for (i in seq_len(nrow(plan))) {
    size <- file.size(plan$from[i])
    moved[i] <- file.rename(plan$from[i], plan$to[i]) && isTRUE(file.size(plan$to[i]) == size)
  }
  if (!all(moved)) {
    cat("! ", sum(!moved), " file(s) could not be moved:\n", sep = "")
    for (f in plan$from[!moved]) cat("  ", rel(f), "\n", sep = "")
  }
  done <- plan[moved, , drop = FALSE]

  #### The download log ####
  log <- read_table("download_log")
  at <- match(log$filepath, rel(done$from))
  log$filepath[!is.na(at)] <- rel(done$to)[at[!is.na(at)]]
  write_table("download_log", log)

  #### The record, so Box and the desktop drop the old copies ####
  sums <- unlist(lapply(unique(dirname(done$to)), function(d) {
    h <- rclone_sha1s(d)
    if (is.null(h)) stop("Could not read the SHA-1s in ", d, " - is rclone installed?", call. = FALSE)
    setNames(h, file.path(d, names(h)))
  }))
  moves <- read_moved_files(moves_path)
  rows <- data.frame(old_path = rel(done$from), new_path = rel(done$to),
                     sha1 = unname(sums[done$to]), moved_on = rep(format(Sys.Date()), nrow(done)),
                     by = rep("device_folders_v2.11.R", nrow(done)), stringsAsFactors = FALSE)
  utils::write.csv(rbind(moves, rows), moves_path, row.names = FALSE, na = "")

  if (metadata_in_git()) {
    commit_metadata(paste0("Device files moved into a folder per device: ",
                           nrow(done), " download log paths updated"))
  }
  cat("\n✓ ", nrow(done), " files moved into ", length(unique(done$serial)),
      " device folders; the download log and data/moved_files.csv updated\n", sep = "")
  cat("Commit the engine with Box upload ticked.\n")
  invisible(TRUE)
}
