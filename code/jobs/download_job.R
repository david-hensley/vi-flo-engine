################################################################################
#  VI-FLO download job
#
#  Pull from Box, fetch whatever is new from ZentraCloud, bring Product 2 up
#  to date, push back.
#
#  One implementation, two triggers: the weekly scheduled task, and
#  tools/download/run_download.bat for when you want the data now. Nothing
#  about the job knows which started it.
#
#  Usage:
#      Rscript "<engine>/code/jobs/download_job.R"
#
#  Exit code 0 on success, 1 on failure - so a scheduler can tell.
#
#
#  WHICH CODE RUNS
#
#  The newest release tag on GitHub, not the engine folder's code. Started
#  from the engine folder - by the scheduled task, run_download.bat or the
#  catch-up prompt - this script only hands over: run_job_from_release()
#  copies the release into a temporary folder, checks it, runs this same
#  script from there, and deletes it. Started from the copy, VI_FLO_RELEASE
#  names the tag and the job runs. See release_functions.R.
#
#  So work lands on main all week without rebuilding anything, and tagging a
#  release is the deliberate "rebuild now". Each Product 2 file records the
#  release that built it.
#
#  The engine folder is still pulled before R starts, by run_download_job.bat:
#  that keeps the handover itself current, and a failed pull still never stops
#  the job.
#
#
#  WHY IT PULLS DATA FIRST
#
#  Box carries whole files. If this machine's copy of download_log.csv is
#  older than Box's and the job appends to it, the push overwrites Box with a
#  version missing whatever the other machine added. Pulling first shrinks the
#  window in which that can happen from a week to the job's own runtime.
#
#  It does not close the window. If somebody is writing metadata on another
#  machine WHILE this runs, one version still wins. That is why the catch-up
#  prompt says not to run it while anyone else is working.
################################################################################

engine_root <- Sys.getenv("VI_FLO_ENGINE_ROOT")

if (!nzchar(engine_root) || !dir.exists(engine_root)) {
  cat("X VI_FLO_ENGINE_ROOT is not set, or does not exist.\n")
  cat("  Run setup_win.exe in the engine repo, then try again.\n")
  quit(status = 1)
}

source(file.path(engine_root, "code/functions/setup_functions.R"))
load_all_functions(quiet = TRUE)


#' Copies between the local data root and Box
#'
#' `copy`, never `sync` - additive, and cannot delete at the destination even
#' if the source is missing files - the verb the sync tool uses. Its
#' exclusions are wider than the tool's, which leaves out only the datamap:
#' R's session files and the clutter Windows and Office leave behind stay
#' off Box too.
#'
#' @param direction "pull" or "push"
#' @return TRUE if rclone succeeded
box_transfer <- function(direction) {

  local_root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (!nzchar(local_root)) {
    cat("  ! VI_FLO_DATA_ROOT is not set - skipping ", direction, "\n", sep = "")
    return(FALSE)
  }

  src <- if (direction == "pull") BOX_DATA_PATH else local_root
  dst <- if (direction == "pull") local_root else BOX_DATA_PATH

  args <- c("copy", shQuote(src), shQuote(dst), "--update",
            "--create-empty-src-dirs", "--stats-one-line", "--stats", "30s")
  # The metadata too, once git carries it on this machine
  for (pat in c("datamap_*.csv", ".Rhistory", ".RData", ".Rproj.user/**",
                "Thumbs.db", ".DS_Store", "~$*", metadata_box_excludes(), ".git/**")) {
    args <- c(args, "--exclude", shQuote(pat))
  }

  cat("  ", direction, "ing ", src, " -> ", dst, "\n", sep = "")

  out <- tryCatch(
    suppressWarnings(system2("rclone", args, stdout = TRUE, stderr = TRUE,
                             timeout = 1800)),
    error = function(e) NULL)

  if (is.null(out)) {
    cat("  ! rclone could not be run\n")
    return(FALSE)
  }

  failed <- !is.null(attr(out, "status")) && attr(out, "status") != 0
  if (failed) {
    cat("  ! rclone ", direction, " failed:\n", sep = "")
    for (l in tail(out, 5)) cat("    ", l, "\n", sep = "")
    return(FALSE)
  }

  cat("  + ", direction, " complete\n", sep = "")
  TRUE
}


################################################################################
#### RUN ####
################################################################################

cat("\n============================================\n")
cat("  VI-FLO download job\n")
cat("  ", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "  on ",
    Sys.info()[["nodename"]], "\n", sep = "")
cat("============================================\n\n")

#### 1. Which code ####
# From the engine folder, hand over to the newest release and exit with its
# status. Nothing below runs here: it runs in the release copy
if (!running_from_release()) {
  # Before the release starts, so its pull cannot bring back what was moved
  # and its push cannot send it back. Here, from the engine folder, so a move
  # recorded after the last release is cleared all the same - see
  # moved_files_functions.R
  cat("Moved files - clearing old copies\n")
  if (exists("apply_moved_files")) {
    tryCatch(apply_moved_files(), error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
  }
  cat("\n")
  quit(status = run_job_from_release())
}
cat("Engine - release ", Sys.getenv(RELEASE_ENV), "\n\n", sep = "")

# From here on, everything said is also written to the log the handover named,
# so a run that stops can be reported with its last lines - see
# run_job_from_release()
job_started <- Sys.time()
if (nzchar(Sys.getenv("VI_FLO_JOB_LOG"))) {
  job_log <- file(Sys.getenv("VI_FLO_JOB_LOG"), open = "wt")
  sink(job_log, split = TRUE)
}

#### 2. Pull the data ####
cat("Box - pulling anything newer\n")
pulled <- box_transfer("pull")
if (!pulled) {
  # Not fatal. A download that cannot reach Box is still worth having locally,
  # and the push afterwards will fail the same way and say so.
  cat("  ! continuing anyway - the data is still worth fetching\n")
}
if (exists("apply_moved_files")) {
  tryCatch(apply_moved_files(quiet = TRUE), error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
}
cat("\n")

# The metadata, from GitHub once it is in git here. Before anything is
# written, so the job's rows go on top of the other machine's
job_node <- Sys.info()[["nodename"]]
if (metadata_in_git()) {
  cat("Metadata - pulling from GitHub\n")
  tryCatch(metadata_sync(paste0("Changes found uncommitted when the download job started on ", job_node)),
           error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
  cat("\n")
}

# The data, from Hugging Face where it is in git here. The job is the one
# publisher of products: what it builds, it sends
options(viflo.publish_products = TRUE)
if (exists("data_sync_all") && any(vapply(DATA_REPOS$key, function(k) metadata_in_git(data_repo_dir(k)), logical(1)))) {
  cat("Data - pulling from Hugging Face\n")
  data_sync_all(paste0("Changes found uncommitted when the download job started on ", job_node),
                quiet = FALSE)
  cat("\n")
}

#### 3. Download ####
token <- Sys.getenv("ZENTRACLOUD_V5_TOKEN")
if (!nzchar(token)) {
  cat("X ZENTRACLOUD_V5_TOKEN is not set in this environment.\n")
  cat("  A scheduled task does not inherit an interactive session's\n")
  cat("  variables - check it is set machine-wide, not just for your user.\n")
  quit(status = 1)
}

if (!requireNamespace("zentraR", quietly = TRUE)) {
  cat("X the zentraR package is not installed.\n")
  quit(status = 1)
}

zentraR::zc_set_key(token)

result <- tryCatch(zentra_download(),
                   error = function(e) {
                     cat("X download failed: ", conditionMessage(e), "\n", sep = "")
                     NULL
                   })

if (is.null(result)) quit(status = 1)

#### 4. Product 2 - rebuild whatever is now out of date ####
# Station-years fed by what was just downloaded, by a HOBO offload ingested
# midweek, by metadata corrected since the last run, or by a change to the
# engine's Product 2 code. A failure here is reported and never stops the
# push: the downloaded data still has to reach Box. The release copy is a
# clean checkout, so build_p2() can name the commit - and the release - that
# built each file.
# Committed before Product 2 is built, so each file can name the metadata
# commit it was built from
if (metadata_in_git()) {
  tryCatch(metadata_sync(paste0("Download job on ", job_node, ": ",
                                if (is.data.frame(result)) sum(result$rows > 0) else 0,
                                " device(s) with new readings"),
                         quiet = TRUE),
           error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
}
if (exists("data_sync")) {
  data_sync("device-data", paste0("Download job on ", job_node, ": ",
                                  if (is.data.frame(result)) sum(result$rows > 0) else 0,
                                  " device(s) with new readings"), quiet = TRUE)
}

cat("\nProduct 2 - rebuilding what is out of date\n")
p2_ok <- tryCatch({
  build_p2_stale()
  TRUE
}, error = function(e) {
  cat("X Product 2 not rebuilt: ", conditionMessage(e), "\n", sep = "")
  FALSE
})

#### 5. Push ####
cat("\nBox - pushing what changed\n")
pushed <- box_transfer("push")

# Anything the build wrote to the metadata, and the run's own log row
if (metadata_in_git()) {
  tryCatch(metadata_sync(paste0("Download job on ", job_node, ": after Product 2"), quiet = TRUE),
           error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
}
# Product 2 as this release built it - published only here
if (exists("data_sync")) {
  data_sync("products", paste0("Product 2 built by ", build_release(), " on ", job_node), quiet = TRUE)
}

#### 6. What needs attention ####
# The job has just asked the API about every device, so the answers are as
# fresh as they will ever be. Said here, and sent as the weekly email
todo <- tryCatch(get_network_todo(), error = function(e) NULL)
if (!is.null(todo)) try(print_network_todo(todo, quiet_if_clean = TRUE), silent = TRUE)

cat("\nEmail\n")
problems <- c(if (!p2_ok) "Product 2 was not brought up to date",
              if (!pushed) "The data was fetched, but not pushed to Box")
send_weekly_email(weekly_email_ran(todo, job_started, Sys.time(), downloaded = result, problems = problems))
# Sent or not, this run has had its say: the handover does not send another
if (nzchar(Sys.getenv("VI_FLO_JOB_MAILED"))) writeLines("", Sys.getenv("VI_FLO_JOB_MAILED"))

cat("\n============================================\n")
if (!p2_ok) cat("  Product 2 was NOT brought up to date - see above.\n")
if (pushed) {
  cat("  Done.\n")
} else {
  cat("  Data fetched, but NOT pushed to Box.\n")
  cat("  This machine now holds data no other copy has.\n")
}
cat("============================================\n\n")

quit(status = if (pushed) 0 else 1)
