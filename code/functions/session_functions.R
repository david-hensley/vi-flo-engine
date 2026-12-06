################################################################################
#                           SESSION STATUS                                     #
#                                                                              #
# What a person needs to know on opening a session, without having to ask:     #
# whether work was left uncommitted on this machine or another, how the data   #
# root differs from Box (on a machine not yet in git), when the archive last   #
# updated, and whether anything is unfinished. Whether the metadata is valid   #
# follows, on its own line.                                                    #
#                                                                              #
# Every one of those has been a real question. Working across two machines,    #
# "which one did I last use, and did I commit?" is not answerable from memory  #
# and is expensive to get wrong.                                               #
#                                                                              #
# get_session_status() gathers; print_session_status() renders. Separate, so   #
# a dashboard or a scheduled job can use the same facts without a console.     #
################################################################################


# The Box location, as rclone addresses it. Not a path on any disk - "Box:" is
# the remote you configured, and what follows is a location in the Box account
# itself, so this is the same string on every machine.
#
# Deliberately a constant here rather than an entry in the datamap or a new
# config file. The whole Box check is temporary: it exists because the archive
# lives on Box today, and it disappears when the archive moves to Hugging Face
# and metadata to git. Keeping it in the file that will be deleted means
# nothing else has to learn about it and then forget.
BOX_DATA_PATH <- "Box:/VI-FLO/Core/data"


#' Runs a git command in a repository, returning its output
#'
#' @param args Character vector of arguments
#' @param repo Character. Repository directory
#' @param timeout Numeric. Seconds before giving up
#' @return Character vector of output lines, or NULL if git could not run
git_run <- function(args, repo, timeout = 10) {
  if (!dir.exists(file.path(repo, ".git"))) return(NULL)

  out <- tryCatch(
    suppressWarnings(
      system2("git", c("-C", shQuote(repo), args),
              stdout = TRUE, stderr = FALSE, timeout = timeout)),
    error = function(e) NULL)

  if (is.null(out)) return(NULL)
  if (!is.null(attr(out, "status")) && attr(out, "status") != 0) return(NULL)
  out
}


#' State of a git repository
#'
#' Fetches first, so "behind" means something. Without it the answer is only
#' about this machine, and the question that prompted this was about the other
#' one. A failed fetch is not an error - it usually means no network, and the
#' local facts are still worth reporting.
#'
#' @param repo Character. Repository directory
#' @param fetch Logical. Contact the remote first
#' @return List with available, clean, uncommitted, ahead, behind, branch
git_state <- function(repo, fetch = TRUE) {

  none <- list(available = FALSE, clean = NA, uncommitted = NA_integer_,
               files = character(0),
               ahead = NA_integer_, behind = NA_integer_, branch = NA_character_,
               fetched = FALSE)

  if (is.null(git_run("rev-parse --git-dir", repo))) return(none)

  fetched <- FALSE
  if (fetch) {
    fetched <- !is.null(git_run(c("fetch", "--quiet"), repo, timeout = 15))
  }

  dirty <- git_run(c("status", "--porcelain"), repo)
  branch <- git_run(c("rev-parse", "--abbrev-ref", "HEAD"), repo)

  counts <- git_run(c("rev-list", "--left-right", "--count", "HEAD...@{u}"), repo)
  ahead <- behind <- NA_integer_
  if (!is.null(counts) && length(counts) == 1) {
    parts <- suppressWarnings(as.integer(strsplit(trimws(counts), "\\s+")[[1]]))
    if (length(parts) == 2) { ahead <- parts[1]; behind <- parts[2] }
  }

  list(available   = TRUE,
       clean       = length(dirty) == 0,
       uncommitted = length(dirty),
       # Named, not counted. "2 uncommitted changes" prompts a second command
       # to find out which, which is the question the line was meant to answer.
       files       = if (length(dirty) > 0) substring(dirty, 4) else character(0),
       ahead       = ahead,
       behind      = behind,
       branch      = if (is.null(branch)) NA_character_ else branch[1],
       fetched     = fetched)
}


#' The most recent scheduled download
#'
#' @return One row of run_log.csv, or NULL
last_run <- function() {
  f <- tryCatch(table_path("run_log"), error = function(e) NULL)
  if (is.null(f) || !file.exists(f)) return(NULL)

  log <- tryCatch(read_table("run_log", remember = FALSE,
                             as_text = c("started_utc", "finished_utc")),
                  error = function(e) NULL)
  if (is.null(log) || nrow(log) == 0) return(NULL)

  log[nrow(log), ]
}


#' The most recent download run that succeeded
#'
#' @return One row of run_log.csv, or NULL
last_ok_run <- function() {
  f <- tryCatch(table_path("run_log"), error = function(e) NULL)
  if (is.null(f) || !file.exists(f)) return(NULL)
  log <- tryCatch(read_table("run_log", remember = FALSE), error = function(e) NULL)
  if (is.null(log)) return(NULL)
  log <- log[log$job %in% "zentra_download" & log$status %in% "ok", , drop = FALSE]
  if (nrow(log) == 0) return(NULL)
  log[nrow(log), ]
}


#' Gathers everything worth knowing at session start
#'
#' @param fetch Logical. Contact the git remote
#' @param box Logical. Ask rclone what Box holds - by default only on a
#'   machine not yet wholly in git
#' @param quiet Logical. Suppress the please-wait line
#' @return List of facts, for printing or for a caller that wants them
get_session_status <- function(fetch = TRUE, box = box_check_needed(), quiet = FALSE) {

  # Said before, not after. The git fetch and the two rclone checks take about
  # a dozen seconds between them, and a console that sits silent for that long
  # looks like it has hung.
  if (!quiet && (fetch || box)) {
    cat("  Checking session status (a few seconds)...\n")
    flush.console()
  }

  list(
    engine   = git_state(Sys.getenv("VI_FLO_ENGINE_ROOT"), fetch = fetch),
    metadata = if (exists("metadata_git_state")) metadata_git_state(fetch = fetch) else NULL,
    data     = if (exists("data_git_state")) data_git_state(fetch = fetch) else NULL,
    run      = last_run(),
    box      = if (box) box_data_state() else NULL
  )
}


#' Renders the session status
#'
#' Silent where there is nothing to say. A line that appears every time is a
#' line that stops being read, so the git state is only mentioned when it is
#' not clean and current.
#'
#' @param status List from get_session_status()
#' @return Invisible TRUE
print_session_status <- function(status) {

  # Overwrite the please-wait line rather than leaving it above the report
  cat("\r", strrep(" ", 48), "\r", sep = "")

  # Every category reports, including when it has nothing to say. Silence is
  # ambiguous - a line that does not appear could mean "checked and fine" or
  # "never ran", and after waiting twelve seconds for the Box check the
  # difference matters.
  label <- function(x) cat("  ", format(x, width = 15), sep = "")

  #### Engine repo ####
  g <- status$engine

  if (!g$available) {
    label("Engine repo:"); cat("not a git checkout\n")
  } else {
    bits <- character(0)
    if (!isTRUE(g$clean)) {
      bits <- c(bits, paste0(g$uncommitted, " uncommitted change",
                             if (g$uncommitted != 1) "s" else ""))
    }
    if (!is.na(g$ahead) && g$ahead > 0) {
      bits <- c(bits, paste0(g$ahead, " commit", if (g$ahead != 1) "s" else "",
                             " not pushed"))
    }
    if (!is.na(g$behind) && g$behind > 0) {
      bits <- c(bits, paste0(g$behind, " commit", if (g$behind != 1) "s" else "",
                             " to pull"))
    }

    if (length(bits) == 0) {
      label("Engine repo:")
      cat(if (g$fetched) "clean and up to date\n"
          else "clean locally (could not reach the remote)\n")
    } else {
      label("Engine repo:"); cat(paste(bits, collapse = ", "), "\n", sep = "")

      for (f in head(g$files, 6)) cat("                   ", f, "\n", sep = "")
      if (length(g$files) > 6) {
        cat("                   ... and ", length(g$files) - 6, " more\n", sep = "")
      }
      if (!is.na(g$behind) && g$behind > 0) {
        cat("                   (work from the other machine - pull before editing)\n")
      }
      if (!g$fetched) {
        cat("                   (could not reach the remote - the pull side is unchecked)\n")
      }
    }
  }

  #### Metadata repo ####
  # Synced on opening, so anything here is what that could not do: offline,
  # a conflict, a push refused, or a change made since at the console
  m <- status$metadata
  if (!is.null(m)) {
    if (!isTRUE(m$in_git)) {
      label("Metadata:"); cat("carried by Box (not in git on this machine)\n")
    } else {
      bits <- character(0)
      if (!isTRUE(m$clean)) bits <- c(bits, paste0(m$uncommitted, " uncommitted change",
                                                  if (m$uncommitted != 1) "s"))
      if (!is.na(m$ahead) && m$ahead > 0) bits <- c(bits, paste0(m$ahead, " commit",
                                                    if (m$ahead != 1) "s", " not sent"))
      if (!is.na(m$behind) && m$behind > 0) bits <- c(bits, paste0(m$behind, " commit",
                                                      if (m$behind != 1) "s", " to pull"))
      label("Metadata:")
      if (length(bits) == 0) {
        cat(if (m$fetched) "in git, up to date\n" else "in git (could not reach GitHub)\n")
      } else {
        cat(paste(bits, collapse = ", "), "\n", sep = "")
        for (f in head(m$files, 6)) cat("                   ", f, "\n", sep = "")
      }
    }
  }

  #### Data on Hugging Face ####
  # One line for the four datasets when all is well; a line each that is not
  d <- status$data
  if (!is.null(d)) {
    in_git <- vapply(d, function(x) isTRUE(x$in_git), logical(1))
    if (!any(in_git)) {
      label("Data:"); cat("carried by Box (not on Hugging Face on this machine)\n")
    } else {
      notes <- character(0)
      for (k in names(d)[in_git]) {
        x <- d[[k]]
        bits <- character(0)
        if (!isTRUE(x$clean)) bits <- c(bits, paste0(x$uncommitted, if (k == "products") " built here" else " uncommitted"))
        if (!is.na(x$ahead) && x$ahead > 0) bits <- c(bits, paste0(x$ahead, " not sent"))
        if (!is.na(x$behind) && x$behind > 0) bits <- c(bits, paste0(x$behind, " to pull"))
        if (!isTRUE(x$fetched)) bits <- c(bits, "could not reach Hugging Face")
        if (length(bits) > 0) notes <- c(notes, paste0(k, ": ", paste(bits, collapse = ", ")))
      }
      label("Data:")
      if (length(notes) == 0) {
        cat("on Hugging Face, up to date",
            if (!all(in_git)) paste0(" (", paste(names(d)[!in_git], collapse = ", "), " not yet)"), "\n", sep = "")
      } else {
        cat(notes[1], "\n", sep = "")
        for (n in notes[-1]) cat("                 ", n, "\n", sep = "")
      }
    }
  }

  #### Box ####
  print_box_state(status$box)

  #### Last download ####
  r <- status$run
  if (is.null(r)) {
    label("Last download:"); cat("no runs recorded\n")
  } else {
    when <- tryCatch(as.POSIXct(r$started_utc, tz = "UTC"), error = function(e) NA)
    if (is.na(when)) {
      label("Last download:"); cat("unreadable run log\n")
    } else {
      days <- as.numeric(difftime(Sys.time(), when, units = "days"))
      label("Last download:")
      cat(format(when, "%Y-%m-%d"), "  (",
          if (days < 1) "today" else paste0(round(days), "d ago"), ")",
          if (!identical(r$status, "ok")) paste0("  - ", r$status) else "",
          "\n", sep = "")
      # Why a run did not succeed, in its own words - most often, since v2.10,
      # a handover to the release that could not be made
      if (!identical(r$status, "ok") && !is.null(r$message) && !is.na(r$message) &&
          nzchar(r$message)) {
        for (l in strwrap(r$message, width = 58)) cat("                   ", l, "\n", sep = "")
      }
      if (days > 8) cat("                   the archive is going stale\n")
    }
  }

  cat("\n")
  invisible(TRUE)
}


#' Renders how the data root stands against Box
#'
#' The same lines whether they come from start.R or from the launcher, so the
#' two never describe one state in two ways.
#'
#' @param b List from box_data_state(), or NULL if Box was not checked
#' @return Invisible TRUE
print_box_state <- function(b) {
  label <- function(x) cat("  ", format(x, width = 15), sep = "")

  if (is.null(b)) {
    label("Box:"); cat("not checked - box_check() checks it\n")
  } else if (!isTRUE(b$available)) {
    label("Box:"); cat("could not check - ", b$reason, "\n", sep = "")
  } else {
    pull <- if (is.na(b$missing_here)) 0 else b$missing_here
    push <- if (is.na(b$missing_there)) 0 else b$missing_there
    diff <- if (is.na(b$differing)) 0 else b$differing

    if (pull + push + diff == 0) {
      label("Box:"); cat("in sync\n")
    } else {
      # Stated, not interpreted. A file on one side and not the other means
      # either that it was added there or removed here, and rclone cannot tell
      # which - so neither can this. Saying "PULL before working" would be
      # wrong half the time, and a warning that is wrong half the time is one
      # nobody reads.
      label("Box:")
      cat("differs\n")

      show <- function(heading, files, n) {
        if (n == 0) return(invisible(NULL))
        cat("                   ", heading, "\n", sep = "")
        for (f in head(files, 6)) cat("                     ", f, "\n", sep = "")
        if (length(files) > 6) {
          cat("                     ... and ", length(files) - 6, " more\n", sep = "")
        }
        # Counted but unnamed means rclone said how many without saying which
        if (length(files) == 0) {
          cat("                     (", n, " file", if (n != 1) "s" else "",
              ", not named by rclone)\n", sep = "")
        }
      }

      show("on Box, not here:", b$files_on_box, pull)
      show("here, not on Box:", b$files_here, push)
      show("on both but different:", b$files_differ, diff)
    }
  }
  invisible(TRUE)
}


#' Whether this machine still needs the Box check on opening
#'
#' Not once its metadata and all four datasets are in git: they sync on
#' opening, and Box only carries a copy. Until then - a machine not yet
#' joined - Box is how the other machine's work arrives, and the check is
#' what says a copy is stale. box_check() runs it by hand either way.
#'
#' @return Logical
box_check_needed <- function() {
  in_git <- function(repo) !is.null(repo) && metadata_in_git(repo)
  if (!exists("DATA_REPOS") || !in_git(metadata_repo())) return(TRUE)
  !all(vapply(DATA_REPOS$key, function(k) in_git(tryCatch(data_repo_dir(k), error = function(e) NULL)),
              logical(1)))
}


#' Checks this machine's data against Box, by hand
#'
#' @return Invisibly, the box_data_state() result
box_check <- function() {
  cat("  Checking this machine's data against Box (a few seconds)...\n")
  flush.console()
  state <- box_data_state()
  cat("\r", strrep(" ", 64), "\r", sep = "")
  print_box_state(state)
  invisible(state)
}


#' Whether a box_data_state() result shows the two copies differing
#'
#' @param b List from box_data_state()
#' @return TRUE, FALSE, or NA when Box could not be checked
box_differs <- function(b) {
  if (is.null(b) || !isTRUE(b$available)) return(NA)
  n <- function(x) if (is.null(x) || is.na(x)) 0 else x
  n(b$missing_here) + n(b$missing_there) + n(b$differing) > 0
}


#' The Box check the launcher runs before opening the metadata manager
#'
#' The launcher opens the manager without start.R, so until now nothing said
#' when this machine's data was behind Box. On 28 November 2026 a session
#' changed known_unattributed.csv before a pull, and the pull then kept the
#' local copy because it was newer: a copy pulls only what is newer, so an edit
#' made on stale data wins. Saying so before the menu, and naming the files,
#' is the whole remedy.
#'
#' Asks only when the copies differ. In sync it says so in one line and goes
#' on; when Box cannot be reached it says that, and goes on too, since working
#' offline is sometimes the point and this is a warning, not a lock.
#'
#' Skipped on a machine wholly in git, where the metadata and the data sync
#' on opening instead; box_check() runs it by hand.
#'
#' @param state List from box_data_state(). Taken as an argument so it can be
#'   given; by default the check is run here
#' @return TRUE to open the menu, FALSE to stop
launcher_box_check <- function(state = NULL) {
  if (is.null(state) && !box_check_needed()) {
    print_box_state(NULL)
    cat("\n")
    return(TRUE)
  }
  if (is.null(state)) {
    cat("  Checking this machine's data against Box (a few seconds)...\n")
    flush.console()
    state <- box_data_state()
    cat("\r", strrep(" ", 64), "\r", sep = "")
  }

  print_box_state(state)
  if (!isTRUE(box_differs(state))) {
    cat("\n")
    return(TRUE)
  }

  cat("\n  This machine's data and Box differ. If the other machine has newer\n")
  cat("  work, pull it with the sync tool before changing anything: an edit\n")
  cat("  made on an out-of-date copy is kept over the newer one.\n\n")
  answer <- ui_yes_no("Open the metadata manager anyway?", allow_quit = FALSE)
  if (answer == "Y") {
    cat("\n")
    return(TRUE)
  }
  cat("\n  Not opened. Bring the two in line with the sync tool, then open the\n")
  cat("  launcher again.\n\n")
  FALSE
}


#' How the local data root differs from Box
#'
#' `rclone check` compares listings by size and modification time. Nothing is
#' transferred and nothing can be deleted - it only reports.
#'
#' Run in both directions, because the two answers mean different things. Files
#' present on Box but not here mean somebody worked on the other machine and
#' this copy is stale. Files here but not on Box mean this session's work -
#' metadata, an ingested .hobo file, a station photo - has not been pushed.
#'
#' The whole data root, not just metadata. The manager writes archive files too,
#' and a check that covered only metadata would call a session clean while an
#' ingested file existed nowhere else.
#'
#' Around six seconds for 650 files. Slow enough to notice, worth it for one
#' answer about everything rather than two about parts.
#'
#' @param timeout Numeric. Seconds before giving up
#' @return List with available, missing_here, missing_there, differing, reason
box_data_state <- function(timeout = 60) {

  none <- function(reason) list(available = FALSE, missing_here = NA_integer_,
                                missing_there = NA_integer_,
                                differing = NA_integer_, reason = reason)

  box_data <- BOX_DATA_PATH
  local_root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (!nzchar(local_root)) return(none("VI_FLO_DATA_ROOT not set"))

  # datamap_*.csv is machine-specific by design and is never synced. The rest
  # is editor and OS litter - not data, and a sync warning driven by a stray
  # .Rhistory is a warning that stops being read.
  ignore <- c("datamap_*.csv", ".Rhistory", ".RData", ".Rproj.user/**",
              "Thumbs.db", ".DS_Store", "~$*")
  # And the metadata, once git carries it here; and git's own folders always
  if (exists("metadata_box_excludes")) ignore <- c(ignore, metadata_box_excludes())
  ignore <- c(ignore, ".git/**")

  check <- function(src, dst) {
    args <- c("check", shQuote(src), shQuote(dst), "--one-way")
    for (pat in ignore) args <- c(args, "--exclude", shQuote(pat))

    out <- tryCatch(
      suppressWarnings(
        system2("rclone", args, stdout = TRUE, stderr = TRUE, timeout = timeout)),
      error = function(e) NULL)

    if (is.null(out)) return(NULL)

    grab <- function(pattern) {
      hit <- grep(pattern, out, value = TRUE)
      if (length(hit) == 0) return(0L)
      as.integer(sub(paste0(".*?(\\d+) ", pattern, ".*"), "\\1", hit[1]))
    }

    # The filenames, not only the counts. rclone names each one on an ERROR
    # line; discarding them meant the report could say how many differed but
    # not which, leaving the reader to go and run something to find out.
    detail <- function(marker) {
      hits <- grep(paste0("ERROR : .*: ", marker), out, value = TRUE)
      if (length(hits) == 0) return(character(0))
      trimws(sub("^.*ERROR : (.*?): .*$", "\\1", hits))
    }

    list(missing   = grab("files missing"),
         differing = grab("differences found"),
         missing_files   = detail("file not in"),
         differing_files = detail("sizes differ|md5 differ|modification time"))
  }

  # What Box has that we do not
  from_box <- check(box_data, local_root)
  if (is.null(from_box)) return(none("rclone could not be reached"))

  # What we have that Box does not
  from_here <- check(local_root, box_data)

  list(available     = TRUE,
       missing_here  = from_box$missing,
       missing_there = if (is.null(from_here)) NA_integer_ else from_here$missing,
       differing     = from_box$differing,
       files_on_box  = from_box$missing_files,
       files_here    = if (is.null(from_here)) character(0) else from_here$missing_files,
       files_differ  = from_box$differing_files,
       reason        = "")
}
