################################################################################
#                         OFFLINE SNAPSHOTS                                    #
#                                                                              #
# A copy of everything VI-FLO is, on a drive that is unplugged the rest of     #
# the time - against the day GitHub, Hugging Face, Box and both machines are   #
# all out of reach at once. Separate from any other backup, and stamped: each  #
# holds the data, the metadata with its whole history, and the engine with     #
# its tags, all as they stood together, under the release current then.       #
#                                                                              #
#   <drive>/VI-FLO snapshots/vi-flo_v2.11.0_2026-12-06/                        #
#       data/             the data root as plain files - nothing needed to     #
#                         open them                                            #
#       metadata.bundle   the metadata's git repository, whole history         #
#       engine.bundle     the engine's, every commit and release tag           #
#       sha1sums.txt      every data file's fingerprint                        #
#       snapshot.txt      what it holds, and when it was checked               #
#                                                                              #
# make_snapshot() makes one and checks every file against the original before  #
# calling it good; only then does it drop snapshots over 24 months old. Each   #
# good one is a row of snapshot_log.csv, which the to-do list reads: one is    #
# due a month after the last, or as soon as a release is tagged after it.     #
# check_snapshot() re-reads one against its own fingerprints at any time;      #
# restore_snapshot() rebuilds a data root and engine from one.                 #
#                                                                              #
# The copying and checking is rclone's, already on every machine for Box.      #
################################################################################


SNAPSHOT_FOLDER     <- "VI-FLO snapshots"
SNAPSHOT_DUE_DAYS   <- 30     # a month after the last
SNAPSHOT_KEEP_MONTHS <- 24    # older ones go, once a new one has passed


#' Runs rclone, returning ok and its output
#'
#' No time limit: a first snapshot to a slow drive takes hours. With a log,
#' rclone writes its progress there once a minute, and the output returned is
#' the log's end.
snapshot_rclone <- function(args, log = NULL) {
  if (!is.null(log)) args <- c(args, "--stats", "1m", "--stats-one-line", "--stats-log-level", "NOTICE",
                               "--log-file", shQuote(log))
  out <- tryCatch(suppressWarnings(system2("rclone", args, stdout = TRUE, stderr = TRUE)),
                  error = function(e) structure(conditionMessage(e), status = 127L))
  if (!is.null(log) && file.exists(log)) out <- c(out, tail(readLines(log, warn = FALSE), 4))
  list(ok = is.null(attr(out, "status")) || attr(out, "status") == 0, out = as.character(out))
}


#' The release a snapshot is stamped with, and the commits under it
#'
#' @param engine Character. The engine folder
#' @return List: release, engine_commit, metadata_commit
snapshot_stamp <- function(engine = Sys.getenv("VI_FLO_ENGINE_ROOT")) {
  rel <- tryCatch(local_newest_release(engine), error = function(e) NULL)
  head <- release_git(c("rev-parse", "--short", "HEAD"), engine)
  list(release = if (is.null(rel)) "untagged" else rel$tag,
       engine_commit = if (head$ok) head$out[1] else NA_character_,
       metadata_commit = if (exists("metadata_commit_id")) metadata_commit_id() else NA_character_)
}


#' Makes an offline snapshot on a drive
#'
#' Commits any loose metadata first, so the bundle is the metadata as it
#' stands. Copies the data root - every file but git's own folders and this
#' machine's datamap - fingerprints it, and checks the copy against the
#' original file by file. Bundles the metadata's repository and the engine's.
#' Only a snapshot that passes is recorded, and only then are snapshots over
#' 24 months old removed. An unfinished snapshot of the same release and day -
#' one stopped or failed - is picked up where it stopped, not begun again.
#'
#' @param drive Character. Where the drive is - "E:/", or any folder
#' @param engine Character. The engine folder
#' @return Invisibly, the snapshot's folder; stops if anything fails
make_snapshot <- function(drive, engine = Sys.getenv("VI_FLO_ENGINE_ROOT")) {
  if (!dir.exists(drive)) stop("No drive or folder at ", drive, " - is it plugged in?", call. = FALSE)
  root <- normalizePath(Sys.getenv("VI_FLO_DATA_ROOT"), winslash = "/")
  home <- paste0(sub("[/\\\\]+$", "", drive), "/", SNAPSHOT_FOLDER)   # "D:/" and "D:" alike
  dir.create(home, showWarnings = FALSE, recursive = TRUE)

  if (metadata_in_git()) commit_metadata(paste0("Uncommitted metadata, before a snapshot on ",
                                                Sys.info()[["nodename"]]))
  stamp <- snapshot_stamp(engine)
  name <- paste0("vi-flo_", stamp$release, "_", format(Sys.Date()))
  dest <- file.path(home, name)
  finished <- function(d) file.exists(file.path(d, "snapshot.txt"))
  n <- 2
  while (dir.exists(dest) && finished(dest)) {
    dest <- file.path(home, paste0(name, "_", n)); n <- n + 1
  }
  resumed <- dir.exists(dest)
  name <- basename(dest)
  dir.create(dest, showWarnings = FALSE)
  say <- function(...) { cat("  ", ..., "\n", sep = ""); flush.console() }
  fail <- function(what, out) {
    stop(what, " - the snapshot at ", dest, " is unfinished; run make_snapshot() again to pick it up.\n  ",
         paste(tail(out, 4), collapse = "\n  "), call. = FALSE)
  }
  cat("\nSnapshot ", name, if (resumed) " - unfinished, picking up where it stopped", "\n", sep = "")

  #### The data ####
  excl <- c("--exclude", ".git/**", "--exclude", "datamap_*.csv")
  log <- file.path(dest, "copy.log")
  say("copying the data root - progress once a minute in ", log, "...")
  r <- snapshot_rclone(c("copy", shQuote(root), shQuote(file.path(dest, "data")), excl), log = log)
  if (!r$ok) fail("The copy failed", r$out)
  say("checking every file against the original...")
  r <- snapshot_rclone(c("check", shQuote(root), shQuote(file.path(dest, "data")), "--one-way", excl))
  if (!r$ok) fail("The copy does not match the data root", r$out)
  r <- snapshot_rclone(c("hashsum", "sha1", shQuote(file.path(dest, "data")),
                         "--output-file", shQuote(file.path(dest, "sha1sums.txt"))))
  if (!r$ok) fail("The fingerprints could not be taken", r$out)
  sums <- readLines(file.path(dest, "sha1sums.txt"), warn = FALSE)
  bytes <- sum(file.size(list.files(file.path(dest, "data"), recursive = TRUE, all.files = TRUE,
                                    full.names = TRUE)))

  #### The metadata and the engine, with their histories ####
  bundle <- function(repo, file) {
    if (!dir.exists(file.path(repo, ".git"))) return(FALSE)
    b <- release_git(c("bundle", "create", shQuote(file.path(dest, file)), "--all"), repo, timeout = 600)
    v <- release_git(c("bundle", "verify", shQuote(file.path(dest, file))), repo, timeout = 600)
    if (!b$ok || !v$ok) fail(paste0(file, " could not be made"), c(b$out, v$out))
    TRUE
  }
  say("bundling the metadata's history and the engine's...")
  has_meta <- bundle(metadata_repo(), "metadata.bundle")
  has_engine <- bundle(engine, "engine.bundle")

  #### What it is ####
  writeLines(c(
    paste0("VI-FLO snapshot ", name),
    "",
    paste0("Made:            ", format(Sys.time(), "%Y-%m-%d %H:%M %Z"), " on ", Sys.info()[["nodename"]]),
    paste0("Release:         ", stamp$release),
    paste0("Engine commit:   ", stamp$engine_commit, if (!has_engine) " (no bundle - not a git folder)"),
    paste0("Metadata commit: ", stamp$metadata_commit, if (!has_meta) " (no bundle - not in git)"),
    paste0("Data:            ", length(sums), " files, ", format(round(bytes / 1e6, 1), nsmall = 1), " MB"),
    "Checked:         every data file against the original, and both bundles",
    "",
    "To restore: start R, source the engine's code/start.R from any copy, and",
    "  restore_snapshot(\"<this folder>\", \"<an empty folder>\")",
    "or by hand: data/ is the data root; git clone metadata.bundle into",
    "data/metadata/internal; git clone engine.bundle, and check out the release."
  ), file.path(dest, "snapshot.txt"))

  append_rows("snapshot_log", data.frame(
    made_utc = format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC"),
    machine = Sys.info()[["nodename"]], release = stamp$release,
    engine_commit = stamp$engine_commit, metadata_commit = stamp$metadata_commit,
    folder = name, files = length(sums), bytes = bytes, stringsAsFactors = FALSE))
  if (metadata_in_git()) commit_metadata(paste0("Snapshot ", name, " made and checked"))

  #### Only now, the old ones ####
  gone <- prune_snapshots(home)

  cat("\u2713 ", name, ": ", length(sums), " files, ", format(round(bytes / 1e6, 1), nsmall = 1),
      " MB, checked", if (length(gone)) paste0("; ", length(gone), " over 24 months old removed"), "\n", sep = "")
  invisible(dest)
}


#' Removes snapshots over 24 months old
#'
#' By the date in each folder's name. Never the newest, whatever its age.
#'
#' @param home Character. The snapshots folder
#' @param today Date
#' @return Character, the folders removed
prune_snapshots <- function(home, today = Sys.Date()) {
  folders <- list.dirs(home, recursive = FALSE, full.names = FALSE)
  dated <- regmatches(folders, regexpr("[0-9]{4}-[0-9]{2}-[0-9]{2}", folders))
  folders <- folders[grepl("[0-9]{4}-[0-9]{2}-[0-9]{2}", folders)]
  if (length(folders) <= 1) return(character(0))
  made <- as.Date(dated)
  limit <- seq(today, by = paste0("-", SNAPSHOT_KEEP_MONTHS, " months"), length.out = 2)[2]
  old <- folders[made < limit & made < max(made)]
  for (f in old) unlink(file.path(home, f), recursive = TRUE, force = TRUE)
  old
}


#' Re-reads a snapshot against its own fingerprints
#'
#' @param snapshot Character. The snapshot's folder
#' @return Invisibly TRUE when every file matches; stops otherwise
check_snapshot <- function(snapshot) {
  sums <- file.path(snapshot, "sha1sums.txt")
  if (!file.exists(sums)) stop("Not a snapshot, or not a finished one: ", snapshot, call. = FALSE)
  r <- snapshot_rclone(c("checksum", "sha1", shQuote(sums), shQuote(file.path(snapshot, "data"))))
  for (b in c("metadata.bundle", "engine.bundle")) {
    p <- file.path(snapshot, b)
    if (file.exists(p)) {
      v <- release_git(c("bundle", "list-heads", shQuote(p)), tempdir())
      if (!v$ok) stop(b, " does not verify:\n  ", paste(tail(v$out, 3), collapse = "\n  "), call. = FALSE)
    }
  }
  if (!r$ok) stop("Files that do not match their fingerprints:\n  ",
                  paste(tail(r$out, 10), collapse = "\n  "), call. = FALSE)
  cat("\u2713 ", basename(snapshot), ": every file and both bundles as they were made\n", sep = "")
  invisible(TRUE)
}


#' Rebuilds a data root and an engine from a snapshot
#'
#' Into an empty folder: <to>/data, the data root, its metadata a git
#' repository again with its whole history; <to>/engine, the engine at the
#' snapshot's release. Point VI_FLO_DATA_ROOT and VI_FLO_ENGINE_ROOT at them -
#' setup_win.exe does - and the engine runs as it did. The metadata and the
#' engine know their old remotes; the data's folders are plain, and become
#' datasets again with data_adopt().
#'
#' @param snapshot Character. The snapshot's folder
#' @param to Character. An empty or new folder
#' @return Invisibly, the two folders
restore_snapshot <- function(snapshot, to) {
  if (!file.exists(file.path(snapshot, "sha1sums.txt"))) {
    stop("Not a snapshot: ", snapshot, call. = FALSE)
  }
  if (dir.exists(to) && length(list.files(to, all.files = TRUE, no.. = TRUE)) > 0) {
    stop(to, " is not empty", call. = FALSE)
  }
  dir.create(to, showWarnings = FALSE, recursive = TRUE)
  data <- file.path(to, "data"); engine <- file.path(to, "engine")
  meta <- file.path(data, "metadata", "internal")

  r <- snapshot_rclone(c("copy", shQuote(file.path(snapshot, "data")), shQuote(data)))
  if (!r$ok) stop("The data could not be copied:\n  ", paste(tail(r$out, 3), collapse = "\n  "), call. = FALSE)

  if (file.exists(file.path(snapshot, "metadata.bundle"))) {
    # The plain copy aside; the repository in its place, its history whole
    plain <- paste0(meta, "_plain")
    file.rename(meta, plain)
    c1 <- release_git(c("clone", "--quiet", shQuote(file.path(snapshot, "metadata.bundle")), shQuote(meta)),
                      tempdir(), timeout = 600)
    if (!c1$ok) stop("The metadata could not be restored:\n  ", paste(tail(c1$out, 3), collapse = "\n  "), call. = FALSE)
    # Untracked files the plain copy had - its backups, say - kept
    extra <- setdiff(list.files(plain, recursive = TRUE, all.files = TRUE),
                     list.files(meta, recursive = TRUE, all.files = TRUE))
    for (f in extra) {
      dir.create(dirname(file.path(meta, f)), showWarnings = FALSE, recursive = TRUE)
      file.copy(file.path(plain, f), file.path(meta, f))
    }
    unlink(plain, recursive = TRUE)
  }
  if (file.exists(file.path(snapshot, "engine.bundle"))) {
    c2 <- release_git(c("clone", "--quiet", shQuote(file.path(snapshot, "engine.bundle")), shQuote(engine)),
                      tempdir(), timeout = 600)
    if (!c2$ok) stop("The engine could not be restored:\n  ", paste(tail(c2$out, 3), collapse = "\n  "), call. = FALSE)
    rel <- sub("^Release: *", "", grep("^Release:", readLines(file.path(snapshot, "snapshot.txt")), value = TRUE))
    if (length(rel) == 1 && rel != "untagged") release_git(c("checkout", "--quiet", rel), engine)
  }
  cat("\u2713 Restored into ", to, ":\n", sep = "")
  cat("    data     ", data, "\n", sep = "")
  cat("    engine   ", engine, if (dir.exists(engine)) "" else " (no engine in the snapshot)", "\n", sep = "")
  cat("  Point VI_FLO_DATA_ROOT and VI_FLO_ENGINE_ROOT at them - setup_win.exe does -\n")
  cat("  and run start.R from the restored engine.\n")
  invisible(c(data = data, engine = engine))
}


#' Whether a snapshot is due, for the to-do list
#'
#' Due a month after the last, or as soon as a release is tagged after it.
#'
#' @param today Date
#' @param newest Character. The newest release tag, NULL to look
#' @return Character, why it is due - or NULL when it is not
snapshot_due <- function(today = Sys.Date(), newest = NULL) {
  log <- tryCatch(read_table("snapshot_log"), error = function(e) NULL)
  if (is.null(newest)) {
    rel <- tryCatch(local_newest_release(Sys.getenv("VI_FLO_ENGINE_ROOT")), error = function(e) NULL)
    newest <- if (is.null(rel)) NA_character_ else rel$tag
  }
  if (is.null(log) || nrow(log) == 0) return("none made yet: make_snapshot(\"E:/\")")
  last <- log[which.max(log$made_utc), ]
  made <- as.Date(as.POSIXct(last$made_utc, tz = "UTC"), tz = "")         # its local day
  days <- as.numeric(today - made)
  if (!is.na(newest) && !newest %in% log$release) {
    return(paste0("none since ", newest, " was tagged: make_snapshot(\"E:/\")"))
  }
  if (days > SNAPSHOT_DUE_DAYS) {
    return(paste0("last made ", round(days), " days ago: make_snapshot(\"E:/\")"))
  }
  NULL
}
