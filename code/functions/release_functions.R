################################################################################
#                       RUNNING THE WEEKLY JOB FROM A RELEASE                  #
#                                                                              #
# The weekly job used to run whatever engine code was newest, so any change    #
# to Product 2's code rebuilt the affected files on the next Monday, on its    #
# own. It now runs the newest release tag on GitHub instead: work lands on     #
# main all week and nothing is rebuilt until a release is tagged. Tagging is   #
# the deliberate "rebuild now".                                                #
#                                                                              #
# The scheduled task still starts download_job.R from the engine folder - the  #
# one where code is written and committed. That copy only hands over: it       #
# fetches the release into a temporary folder, checks it, runs the job from    #
# there, and deletes it. The engine folder is never switched to an old         #
# release underneath anyone, and nothing about the scheduled task changed.     #
#                                                                              #
# Anything that stops the handover - GitHub out of reach, no release, a file   #
# missing from the copy, metadata the release cannot read - is written to the  #
# run log and the job stops. That week nothing is downloaded rather than run   #
# on other code: ZentraCloud keeps 914 days, so the next run catches up.       #
################################################################################


# What a release tag looks like: v2.9.0, v2.10.0, v3.0.0
RELEASE_TAG_PATTERN <- "^v[0-9]+\\.[0-9]+\\.[0-9]+$"

# Set for the job when it runs from a release copy, to the release's tag. Its
# presence is how the job knows it is the copy and not the engine folder
RELEASE_ENV <- "VI_FLO_RELEASE"

# Seconds to wait between making the copy and checking it. Windows Defender
# can quarantine a file a moment after it is written, and a check made too
# soon would find it still there
RELEASE_SETTLE_SECONDS <- 5


#' Whether this R session is running from a release copy
#'
#' @return TRUE or FALSE
running_from_release <- function() {
  nzchar(Sys.getenv(RELEASE_ENV))
}


#' The newest of a set of release tags
#'
#' Compared as numbers, part by part, so v2.10.0 is newer than v2.9.0 - which
#' it would not be compared as text. Anything not shaped like a release tag is
#' ignored.
#'
#' @param tags Character
#' @return Character, one tag, or NA if there is none
newest_release <- function(tags) {
  tags <- unique(tags[grepl(RELEASE_TAG_PATTERN, tags)])
  if (length(tags) == 0) return(NA_character_)
  parts <- do.call(rbind, lapply(strsplit(sub("^v", "", tags), ".", fixed = TRUE), as.integer))
  tags[order(parts[, 1], parts[, 2], parts[, 3], decreasing = TRUE)][1]
}


#' Runs git, returning its output and whether it succeeded
#'
#' Unlike git_run(), which answers quietly with NULL, this keeps git's own
#' words, so a failure can be reported as git put it.
#'
#' @param args Character vector
#' @param repo Character. Run inside this folder, or NULL
#' @param timeout Numeric seconds
#' @return List: ok, out
release_git <- function(args, repo = NULL, timeout = 300) {
  if (!nzchar(Sys.which("git"))) return(list(ok = FALSE, out = "git is not on PATH"))
  if (!is.null(repo)) args <- c("-C", shQuote(repo), args)
  out <- tryCatch(
    suppressWarnings(system2("git", args, stdout = TRUE, stderr = TRUE, timeout = timeout)),
    error = function(e) conditionMessage(e))
  status <- attr(out, "status")
  list(ok = is.null(status) || status == 0, out = as.character(out))
}


#' The release tags on GitHub, and the newest of them
#'
#' Asked of GitHub itself, through the engine folder's remote, so a tag made
#' on the other machine counts the moment it is pushed.
#'
#' @param repo Character. The engine folder
#' @return List: ok, tag, url, problem
remote_newest_release <- function(repo) {
  url <- release_git(c("remote", "get-url", "origin"), repo)
  if (!url$ok || length(url$out) == 0) {
    return(list(ok = FALSE, problem = paste0("the engine folder has no GitHub remote (",
                                             paste(url$out, collapse = " "), ")")))
  }
  url <- trimws(url$out[1])
  r <- release_git(c("ls-remote", "--tags", "--refs", shQuote(url)), timeout = 60)
  if (!r$ok) {
    return(list(ok = FALSE, url = url,
                problem = paste0("GitHub could not be reached: ",
                                 paste(utils::tail(r$out, 2), collapse = " "))))
  }
  tags <- sub("^.*refs/tags/", "", grep("refs/tags/", r$out, value = TRUE))
  tag <- newest_release(tags)
  if (is.na(tag)) {
    return(list(ok = FALSE, url = url, problem = "GitHub has no release tag (vX.Y.Z)"))
  }
  list(ok = TRUE, tag = tag, url = url, problem = NA_character_)
}


#' Copies one release from GitHub into a folder
#'
#' A shallow clone of the tag alone: a few seconds, and a real git checkout,
#' so a build from it can name the commit it was built from.
#'
#' @param url Character. The repository
#' @param tag Character
#' @param dest Character. A folder that does not exist yet
#' @return List: ok, problem
make_release_copy <- function(url, tag, dest) {
  r <- release_git(c("-c", "advice.detachedHead=false", "clone", "--quiet", "--depth", "1",
                     "--branch", shQuote(tag), shQuote(url), shQuote(dest)))
  if (!r$ok) {
    return(list(ok = FALSE, problem = paste0(
      "the release could not be copied from GitHub: ", paste(utils::tail(r$out, 3), collapse = " "),
      " - if git says a file could not be written, antivirus may have blocked it")))
  }
  list(ok = TRUE, problem = NA_character_)
}


#' Files the release holds that its copy does not
#'
#' Compared against the release's own list of files, from git, so nothing has
#' to be listed by hand. A file missing after a clone that git reported as
#' complete has almost certainly been taken by antivirus: Windows Defender
#' once flagged this repository's download as a trojan, most likely over the
#' .ps1 and .bat scripts in tools/download.
#'
#' @param dest Character. The release copy
#' @return Character. Missing paths, relative to the copy; empty if none. NA
#'   if the release's file list could not be read
release_copy_missing <- function(dest) {
  r <- release_git(c("ls-tree", "-r", "--name-only", "HEAD"), dest)
  if (!r$ok) return(NA_character_)
  files <- r$out[nzchar(r$out)]
  files[!file.exists(file.path(dest, files))]
}


#' Metadata tables whose columns the release does not know
#'
#' A release reads the metadata through its own schema, and refuses a table
#' whose header is not exactly what it expects. A change to a table's columns
#' therefore needs a release before any metadata is saved in the new shape -
#' otherwise the job's older code meets a table it cannot read. Checked here,
#' before the job starts, so it is said once, in plain words, rather than as
#' an error from deep inside a download.
#'
#' @param dest Character. The release copy
#' @param meta_dir Character. The metadata folder
#' @return Character. One line per table that differs; empty if none
release_schema_problems <- function(dest, meta_dir = wds("meta_internal")) {
  env <- new.env()
  ok <- tryCatch({
    sys.source(file.path(dest, "code", "functions", "table_functions.R"), envir = env)
    TRUE
  }, error = function(e) FALSE)
  if (!ok || !exists("TABLE_SCHEMA", envir = env, inherits = FALSE)) {
    return("the release's table definitions could not be read")
  }
  schema <- get("TABLE_SCHEMA", envir = env)
  out <- character(0)
  for (name in names(schema)) {
    path <- file.path(meta_dir, schema[[name]]$file)
    if (!file.exists(path) || file.size(path) == 0) next
    header <- names(utils::read.csv(path, nrows = 0, check.names = FALSE))
    expected <- names(schema[[name]]$columns)
    if (!identical(header, expected)) {
      new <- setdiff(header, expected); gone <- setdiff(expected, header)
      out <- c(out, paste0(schema[[name]]$file, ": ",
                           paste(c(if (length(new)) paste("not in the release:", paste(new, collapse = ", ")),
                                   if (length(gone)) paste("missing:", paste(gone, collapse = ", ")),
                                   if (!length(new) && !length(gone)) "columns in a different order"),
                                 collapse = "; ")))
    }
  }
  out
}


#' Writes a run log row for a job that could not start
#'
#' The catch-up prompt counts only runs that succeeded, so a failed handover
#' still prompts a download when a person is next at the keyboard; and the
#' next session's report shows the row's message.
#'
#' @param problem Character
#' @return Invisible TRUE
release_log_failure <- function(problem) {
  now <- Sys.time()
  stamp <- format(now, "%Y-%m-%d %H:%M:%S", tz = "UTC")
  try(append_rows("run_log", data.frame(
    run_id = format(now, "%Y%m%dT%H%M%S", tz = "UTC"),
    started_utc = stamp, finished_utc = stamp, job = "zentra_download",
    status = "failed", message = substr(paste("Not run:", problem), 1, 300),
    machine = unname(Sys.info()[["nodename"]]), stringsAsFactors = FALSE)), silent = TRUE)
  invisible(TRUE)
}


#' Runs a job script from the newest release, in a temporary copy
#'
#' The engine folder's job calls this and exits with what it returns. The
#' release's job runs as a separate R process, with VI_FLO_ENGINE_ROOT
#' pointing at the copy and VI_FLO_RELEASE naming the tag; its output appears
#' as it runs, and its exit status becomes this one's.
#'
#' @param script Character. The job script, relative to the engine root
#' @param repo Character. The engine folder
#' @param keep Logical. Leave the copy in place afterwards - for tests
#' @param check_only Logical. Make the copy and run every check, then stop
#'   before the job - nothing downloaded, nothing logged. To try the handover
#'   on a machine, or to see what antivirus is doing to it
#' @return Integer exit status: the job's, or 1 if it could not be started.
#'   With check_only, 0 if every check passed
run_job_from_release <- function(script = file.path("code", "jobs", "download_job.R"),
                                 repo = Sys.getenv("VI_FLO_ENGINE_ROOT"), keep = FALSE,
                                 check_only = FALSE) {
  started <- Sys.time()
  fail <- function(problem) {
    cat("X ", problem, "\n", sep = "")
    if (check_only) return(1L)
    cat("  Nothing was downloaded this week. ZentraCloud keeps 914 days, so the\n")
    cat("  next run catches up.\n\n")
    release_log_failure(problem)
    if (exists("send_weekly_email")) send_weekly_email(weekly_email_failed(problem, started = started))
    1L
  }

  cat("Engine - finding the newest release on GitHub\n")
  rel <- remote_newest_release(repo)
  if (!rel$ok) return(fail(rel$problem))

  dest <- file.path(tempdir(), paste0("vi-flo-engine_", rel$tag, "_", format(Sys.time(), "%H%M%S")))
  if (!keep) on.exit(unlink(dest, recursive = TRUE, force = TRUE), add = TRUE)

  cat("  copying ", rel$tag, "\n", sep = "")
  made <- make_release_copy(rel$url, rel$tag, dest)
  if (!made$ok) return(fail(made$problem))

  Sys.sleep(getOption("viflo.release_settle", RELEASE_SETTLE_SECONDS))
  missing <- release_copy_missing(dest)
  if (length(missing) == 1 && is.na(missing)) {
    return(fail(paste0("the copy of ", rel$tag, " could not be checked against its file list")))
  }
  if (length(missing) > 0) {
    return(fail(paste0(length(missing), " file(s) missing from the copy of ", rel$tag,
                       ", possibly removed by antivirus: ", paste(missing, collapse = ", "))))
  }

  schema <- release_schema_problems(dest)
  if (length(schema) > 0) {
    return(fail(paste0("the metadata has columns ", rel$tag, " does not know - tag a new ",
                       "release before the job can read it. ", paste(schema, collapse = " | "))))
  }

  job <- file.path(dest, script)
  if (!file.exists(job)) return(fail(paste0(rel$tag, " has no ", script)))

  commit <- release_git(c("rev-parse", "--short", "HEAD"), dest)
  label <- paste0(rel$tag, if (commit$ok) paste0(" (", commit$out[1], ")"))
  if (check_only) {
    cat("  + every file arrived, and the metadata is readable by ", rel$tag, "\n", sep = "")
    cat("  + the job would run ", label, " - stopping here, as asked\n\n", sep = "")
    return(0L)
  }
  cat("  + running ", label, "\n\n", sep = "")

  # Inherited by the child process. Set here and put back afterwards, so this
  # session is left as it was
  old <- Sys.getenv(c("VI_FLO_ENGINE_ROOT", RELEASE_ENV), unset = NA)
  on.exit({
    for (n in names(old)) if (is.na(old[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, as.list(old[n]))
  }, add = TRUE, after = FALSE)
  Sys.setenv(VI_FLO_ENGINE_ROOT = dest)
  do.call(Sys.setenv, stats::setNames(list(rel$tag), RELEASE_ENV))

  # The job writes its output to a log as well as the screen, and leaves a
  # mark once it has sent its own email. A job that stops before then is
  # reported from here, with the log's last lines
  log <- tempfile("vi-flo-job-", fileext = ".log"); mailed <- tempfile("vi-flo-mailed-")
  old_mail <- Sys.getenv(c("VI_FLO_JOB_LOG", "VI_FLO_JOB_MAILED"), unset = NA)
  on.exit({
    for (n in names(old_mail)) if (is.na(old_mail[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, as.list(old_mail[n]))
    unlink(c(log, mailed))
  }, add = TRUE)
  Sys.setenv(VI_FLO_JOB_LOG = log, VI_FLO_JOB_MAILED = mailed)

  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  status <- as.integer(system2(rscript, shQuote(job)))
  if (status != 0 && !file.exists(mailed) && exists("send_weekly_email")) {
    lines <- if (file.exists(log)) readLines(log, warn = FALSE) else character(0)
    said <- grep("^ *X ", lines, value = TRUE)
    why <- if (length(said)) sub("^ *X ", "", said[length(said)])
           else paste0("The job stopped before it finished (exit status ", status, ")")
    send_weekly_email(weekly_email_failed(why, tail(lines, 15), started = started))
  }
  status
}


#' Whether the weekly job is running on GitHub Actions now
#'
#' Asked of GitHub's public API, about the engine's own repository, so a run
#' started on a machine never overlaps one on GitHub's runner. Unknown -
#' offline, or not a GitHub repository - counts as not running.
#'
#' @param repo Character. The engine folder
#' @return TRUE, FALSE, or NA when it could not be told
actions_job_running <- function(repo = Sys.getenv("VI_FLO_ENGINE_ROOT")) {
  if (isTRUE(getOption("viflo.offline"))) return(NA)
  url <- release_git(c("remote", "get-url", "origin"), repo)
  slug <- if (url$ok && length(url$out)) sub("\\.git$", "", sub("^.*github\\.com[:/]", "", trimws(url$out[1]))) else ""
  if (!grepl("^[^/]+/[^/]+$", slug)) return(NA)
  runs <- tryCatch({
    r <- curl::curl_fetch_memory(paste0("https://api.github.com/repos/", slug,
                                        "/actions/runs?status=in_progress&per_page=5"),
                                 handle = curl::new_handle(timeout = 20))
    if (r$status_code != 200) NA else jsonlite::fromJSON(rawToChar(r$content))$total_count
  }, error = function(e) NA)
  if (is.na(runs)) NA else runs > 0
}


#' The newest release tag this engine folder knows, and when it was made
#'
#' Read from the engine folder's own tags, which the sync tool brings down
#' with every pull - no call to GitHub, so the to-do list stays quick.
#'
#' @param repo Character. The engine folder
#' @return List: tag and when (POSIXct, UTC), or NULL if there is no release
local_newest_release <- function(repo = Sys.getenv("VI_FLO_ENGINE_ROOT")) {
  r <- release_git(c("tag", "--list", "v*"), repo, timeout = 20)
  if (!r$ok) return(NULL)
  tag <- newest_release(trimws(r$out))
  if (is.na(tag)) return(NULL)
  # The tag's own date when it carries one, the tagged commit's otherwise -
  # as seconds since 1970, not as text: the text form ends "-04:00" on a
  # machine in the islands and "Z" on one set to UTC, and reading only the
  # first left GitHub's test machine with no date at all
  d <- release_git(c("for-each-ref", shQuote("--format=%(creatordate:unix)"),
                     paste0("refs/tags/", tag)), repo, timeout = 20)
  secs <- if (d$ok && length(d$out) > 0) suppressWarnings(as.numeric(d$out[1])) else NA
  when <- as.POSIXct(secs, origin = "1970-01-01", tz = "UTC")
  list(tag = tag, when = when)
}



#' Stops a migration that would reshape a table before its release is tagged
#'
#' The weekly job runs the newest release tag against today's metadata, and
#' stops on a table whose columns are not the ones its code knows. So a change
#' to a table's columns lands in one sitting, once its work is complete:
#' committed, tagged, then migrated, all before the next job. A migration that
#' adds, removes, renames or reorders a column calls this first, naming the
#' tables it reshapes; run before the tag, it refuses, with nothing changed.
#'
#' Compares the columns this engine folder's code writes with those of the
#' newest release tag, as GitHub has it.
#'
#' @param tables Character. The tables the migration reshapes
#' @param repo Character. The engine folder
#' @param current List. The schema the migration writes - this code's own
#' @return Invisibly, the release tag; or stops
require_released_schema <- function(tables, repo = Sys.getenv("VI_FLO_ENGINE_ROOT"),
                                    current = TABLE_SCHEMA) {
  release_git(c("fetch", "--quiet", "--tags", "origin"), repo, timeout = 60)
  newest <- local_newest_release(repo)
  if (is.null(newest)) stop("No release tag found in ", repo, call. = FALSE)

  shown <- release_git(c("show", paste0(newest$tag, ":code/functions/table_functions.R")), repo)
  env <- new.env()
  ok <- shown$ok && tryCatch({
    f <- tempfile(fileext = ".R")
    on.exit(unlink(f), add = TRUE)
    writeLines(shown$out, f, useBytes = TRUE)
    sys.source(f, envir = env)
    exists("TABLE_SCHEMA", envir = env, inherits = FALSE)
  }, error = function(e) FALSE)
  if (!ok) stop("The table definitions of ", newest$tag, " could not be read", call. = FALSE)
  released <- get("TABLE_SCHEMA", envir = env)

  unknown <- setdiff(tables, names(current))
  if (length(unknown) > 0) stop("Not a table: ", paste(unknown, collapse = ", "), call. = FALSE)
  same <- vapply(tables, function(t) {
    identical(names(released[[t]]$columns), names(current[[t]]$columns))
  }, logical(1))
  if (!all(same)) {
    stop("The newest release, ", newest$tag, ", does not yet read the new columns of ",
         paste(tables[!same], collapse = ", "), ".\n",
         "  Tag the release that brings them first, then run this - in one sitting,\n",
         "  before the next weekly job. Nothing was changed.", call. = FALSE)
  }
  invisible(newest$tag)
}
