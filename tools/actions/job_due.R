################################################################################
# job_due.R - is the weekly job due?
#
# Run first by every run of the weekly job's workflow. A run started by hand -
# the button, or an email to engine@ - is always due. An overnight try is due
# only inside its window and only if no full run has succeeded lately:
#
#   - inside the window: Monday, and before 6:45 am Virgin Islands time, so a
#     try GitHub fires late can never start the job at a surprise hour, nor be
#     still running when the 7:45 check looks
#   - nothing lately: no full run has succeeded in the last 4 days. A full run
#     is one whose job actually ran - not one that only checked the release,
#     nor an overnight try that stood down
#
# Asks GitHub's own record of the runs; downloads nothing. Writes due=true or
# due=false for the workflow's next job.
################################################################################

JOB_DUE_DAYS <- 4
JOB_WINDOW_END <- "06:45"      # Virgin Islands time, Mondays
JOB_TZ <- "America/St_Thomas"

#' Whether an overnight try should run the job
#'
#' @param runs Data frame: id, title, created (POSIXct), ran (TRUE when its
#'   job ran and succeeded)
#' @param now POSIXct
#' @param event Character. GitHub's event name - "schedule" for an overnight try
#' @param this_run Character. This run's id, never counted
#' @return List: due (TRUE/FALSE), why
job_due <- function(runs, now, event, this_run = NA) {
  if (!identical(event, "schedule")) return(list(due = TRUE, why = "started by hand"))
  local <- as.POSIXlt(now, tz = JOB_TZ)
  if (local$wday != 1) return(list(due = FALSE, why = "not a Monday - an overnight try fired late"))
  if (format(local, "%H:%M") >= JOB_WINDOW_END) {
    return(list(due = FALSE, why = paste0("after ", JOB_WINDOW_END, " - an overnight try fired late")))
  }
  full <- runs[runs$ran & !grepl("check only", runs$title, ignore.case = TRUE) &
                 as.character(runs$id) != as.character(this_run) &
                 runs$created >= now - JOB_DUE_DAYS * 86400, , drop = FALSE]
  if (nrow(full) > 0) {
    last <- max(full$created)
    return(list(due = FALSE, why = paste0("a full run succeeded ",
                                         format(last, "%a %d %b %H:%M", tz = JOB_TZ), " - within ",
                                         JOB_DUE_DAYS, " days")))
  }
  list(due = TRUE, why = paste0("no full run has succeeded in ", JOB_DUE_DAYS, " days"))
}

#' The weekly job's recent runs, from GitHub
#'
#' Each successful run is asked for its jobs: GitHub calls a run whose job
#' was skipped a success too.
#'
#' @return Data frame as job_due() takes
recent_job_runs <- function(repo = Sys.getenv("GITHUB_REPOSITORY"), token = Sys.getenv("GITHUB_TOKEN"),
                            now = Sys.time()) {
  get <- function(path) {
    h <- curl::new_handle(timeout = 30)
    curl::handle_setheaders(h, Authorization = paste("Bearer", token),
                            Accept = "application/vnd.github+json")
    r <- curl::curl_fetch_memory(paste0("https://api.github.com/repos/", repo, path), handle = h)
    if (r$status_code != 200) stop("GitHub answered ", r$status_code, " for ", path, call. = FALSE)
    jsonlite::fromJSON(rawToChar(r$content), simplifyVector = FALSE)
  }
  since <- format(now - (JOB_DUE_DAYS + 1) * 86400, "%Y-%m-%d", tz = "UTC")
  x <- get(paste0("/actions/workflows/weekly-job.yml/runs?status=success&per_page=100&created=%3E%3D", since))
  runs <- x$workflow_runs
  if (!length(runs)) {
    return(data.frame(id = character(0), title = character(0), created = as.POSIXct(character(0)),
                      ran = logical(0)))
  }
  ran <- vapply(runs, function(r) {
    jobs <- get(paste0("/actions/runs/", r$id, "/jobs"))$jobs
    any(vapply(jobs, function(j) identical(j$name, "run") && identical(j$conclusion, "success"), logical(1)))
  }, logical(1))
  data.frame(id = vapply(runs, function(r) as.character(r$id), ""),
             title = vapply(runs, function(r) r$display_title %||% "", ""),
             created = as.POSIXct(vapply(runs, function(r) r$created_at, ""), format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
             ran = ran, stringsAsFactors = FALSE)
}

`%||%` <- function(a, b) if (is.null(a)) b else a

if (identical(Sys.getenv("GITHUB_ACTIONS"), "true") && !nzchar(Sys.getenv("JOB_DUE_NO_MAIN"))) {
  event <- Sys.getenv("GITHUB_EVENT_NAME")
  # Asked on every run, so a run by hand shows the record works before a
  # Monday depends on it
  runs <- recent_job_runs()
  full <- runs[runs$ran & !grepl("check only", runs$title, ignore.case = TRUE) &
                 runs$id != Sys.getenv("GITHUB_RUN_ID"), , drop = FALSE]
  cat("Full runs that succeeded in the last ", JOB_DUE_DAYS + 1, " days: ", nrow(full), "\n", sep = "")
  if (nrow(full)) cat("  latest ", format(max(full$created), "%a %d %b %H:%M", tz = JOB_TZ), "\n", sep = "")
  d <- job_due(runs, Sys.time(), event, Sys.getenv("GITHUB_RUN_ID"))
  cat(if (d$due) "Due" else "Not due", " - ", d$why, "\n", sep = "")
  out <- Sys.getenv("GITHUB_OUTPUT")
  if (nzchar(out)) cat("due=", tolower(d$due), "\n", file = out, append = TRUE, sep = "")
}
