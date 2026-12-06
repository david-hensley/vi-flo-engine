################################################################################
#  VI-FLO download job
#
#  Pull the metadata and the data, fetch whatever is new from ZentraCloud,
#  bring Product 2 up to date, push, and send the weekly email.
#
#  One implementation, several triggers: the weekly run on GitHub Actions, its
#  "Run workflow" button, and tools/download/run_download.bat on a machine for
#  when GitHub's runner is not the place. Nothing about the job knows which
#  started it.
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
#  from the engine folder, this script only hands over: run_job_from_release()
#  copies the release into a temporary folder, checks it, runs this same
#  script from there, and deletes it. Started from the copy, VI_FLO_RELEASE
#  names the tag and the job runs. See release_functions.R.
#
#  So work lands on main all week without rebuilding anything, and tagging a
#  release is the deliberate "rebuild now". Each Product 2 file records the
#  release that built it.
#
#
#  WHERE THE DATA GOES
#
#  The metadata to GitHub, the data and the products to Hugging Face - each a
#  git repository, so the job's work goes on top of whatever a machine sent
#  since, and nothing either side wrote is lost. Box stopped in v2.12: the job
#  neither reads nor writes it.
################################################################################

engine_root <- Sys.getenv("VI_FLO_ENGINE_ROOT")

if (!nzchar(engine_root) || !dir.exists(engine_root)) {
  cat("X VI_FLO_ENGINE_ROOT is not set, or does not exist.\n")
  cat("  Run setup_win.exe in the engine repo, then try again.\n")
  quit(status = 1)
}

source(file.path(engine_root, "code/functions/setup_functions.R"))
load_all_functions(quiet = TRUE)


################################################################################
#### RUN ####
################################################################################

cat("\n============================================\n")
cat("  VI-FLO download job\n")
cat("  ", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "  on ",
    machine_name(), "\n", sep = "")
cat("============================================\n\n")

#### 1. Which code ####
# From the engine folder, hand over to the newest release and exit with its
# status. Nothing below runs here: it runs in the release copy
if (!running_from_release()) {
  # Never two runs at once: on a machine, not while GitHub's is running
  if (!identical(Sys.getenv("GITHUB_ACTIONS"), "true") && exists("actions_job_running") &&
      isTRUE(actions_job_running())) {
    cat("X The weekly job is running on GitHub Actions right now.\n")
    cat("  Two runs at once would each publish; wait until it has finished.\n\n")
    quit(status = 1)
  }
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

#### 2. Pull the metadata and the data ####
# The metadata, from GitHub once it is in git here. Before anything is
# written, so the job's rows go on top of the other machine's
job_node <- machine_name()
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
  cat("  On GitHub Actions it is a repository secret; on a machine, set it with\n")
  cat("  set_api_tokens.py and reopen R.\n")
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
# push: the downloaded data still has to be sent. The release copy is a
# clean checkout, so build_p2() can name the commit - and the release - that
# built each file.
# The readings go first. The download log names their files, so it is sent
# only once they are: a log row on GitHub for a file Hugging Face never got
# names something nowhere - and on GitHub's runner, which is thrown away after
# the run, the file itself is gone. When the readings cannot be sent, the
# metadata and Product 2 are committed here but not sent; ZentraCloud still
# has the readings, and the next run fetches them again.
#
# Committed before Product 2 is built, so each file can name the metadata
# commit it was built from
fetched_msg <- paste0("Download job on ", job_node, ": ",
                      if (is.data.frame(result)) sum(result$rows > 0) else 0,
                      " device(s) with new readings")
sent <- list()
if (exists("data_sync")) {
  sent$device <- data_sync("device-data", fetched_msg, quiet = TRUE)
}
readings_sent <- is.null(sent$device) || sent$device$status %in% c("ok", "not_in_git")
if (metadata_in_git()) {
  tryCatch(if (readings_sent) metadata_sync(fetched_msg, quiet = TRUE) else commit_metadata(fetched_msg),
           error = function(e) cat("  ! ", conditionMessage(e), "\n", sep = ""))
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
# Anything the build wrote to the metadata, and the run's own log row
cat("\nSending\n")
held <- list(status = "held back, as the new readings were not sent")
if (metadata_in_git()) {
  after_msg <- paste0("Download job on ", job_node, ": after Product 2")
  sent$metadata <- if (readings_sent) {
    tryCatch(metadata_sync(after_msg, quiet = TRUE),
             error = function(e) list(status = "failed", detail = conditionMessage(e)))
  } else {
    try(commit_metadata(after_msg), silent = TRUE)
    held
  }
}
# Product 2 as this release built it - published only here, and only on
# readings that are themselves published
if (exists("data_sync")) {
  sent$products <- if (readings_sent) {
    data_sync("products", paste0("Product 2 built by ", build_release(), " on ", job_node), quiet = TRUE)
  } else held
}
not_sent <- names(sent)[!vapply(sent, function(r) identical(r$status, "ok") ||
                                  identical(r$status, "not_in_git"), logical(1))]
what <- c(device = "the new readings", metadata = "the metadata", products = "Product 2")
pushed <- !"device" %in% not_sent

#### 6. What needs attention ####
# The job has just asked the API about every device, so the answers are as
# fresh as they will ever be. Said here, and sent as the weekly email
todo <- tryCatch(get_network_todo(), error = function(e) NULL)
if (!is.null(todo)) try(print_network_todo(todo, quiet_if_clean = TRUE), silent = TRUE)

cat("\nEmail\n")
problems <- c(if (!p2_ok) "Product 2 was not brought up to date",
              vapply(not_sent, function(k) {
                why <- tail(sent[[k]]$detail, 1)
                paste0("Could not send ", what[[k]], " - ", sent[[k]]$status,
                       if (length(why) && nzchar(why)) paste0(": ", why))
              }, character(1)))
send_weekly_email(weekly_email_ran(todo, job_started, Sys.time(), downloaded = result, problems = problems))
# Sent or not, this run has had its say: the handover does not send another
if (nzchar(Sys.getenv("VI_FLO_JOB_MAILED"))) writeLines("", Sys.getenv("VI_FLO_JOB_MAILED"))

cat("\n============================================\n")
if (!p2_ok) cat("  Product 2 was NOT brought up to date - see above.\n")
if (pushed) {
  cat("  Done.\n")
} else {
  cat("  Data fetched, but NOT sent to Hugging Face - nor the metadata or\n")
  cat("  Product 2, which would name readings Hugging Face does not have.\n")
  if (identical(Sys.getenv("GITHUB_ACTIONS"), "true")) {
    cat("  This runner is thrown away; ZentraCloud still has the readings, and the\n")
    cat("  next run fetches them again.\n")
  } else {
    cat("  This machine holds them; they go with its next sync.\n")
  }
}
cat("============================================\n\n")

quit(status = if (pushed) 0 else 1)
