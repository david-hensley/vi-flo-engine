################################################################################
# repair_unsent_downloads_v2.12.R
#
# APPLIED: not yet
#
# The first weekly job on v2.12.0 (6 December 2026, run 20261206T223346)
# fetched 11 files and logged them, but could not send the files to Hugging
# Face - and sent the log anyway. The runner was then thrown away, so
# download_log.csv names 11 files that exist nowhere. ZentraCloud still has
# their readings; the next run fetches them again, under new names.
#
# Removes that run's download_log rows whose file is on neither this machine
# nor Hugging Face. Any row of the run whose file does exist is kept. The run's
# run_log row stays: the run happened.
#
# Not a column change, so it needs no tag. Once, on one machine; the other
# receives it with its next metadata sync.
#
# Usage, after start.R - which brings the data down first, so a file on
# Hugging Face is here too:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/repair_unsent_downloads_v2.12.R"))
#   remove_unsent_downloads()                   # dry run: what it would remove
#   remove_unsent_downloads(dry_run = FALSE)    # removes them, commits and sends
################################################################################

remove_unsent_downloads <- function(run_id = "20261206T223346", dry_run = TRUE) {
  log <- read_table("download_log", as_text = "timestamp_utc")
  root <- Sys.getenv("VI_FLO_DATA_ROOT")
  of_run <- !is.na(log$run_id) & log$run_id == run_id
  gone <- of_run & !file.exists(file.path(root, log$filepath))

  cat("Run ", run_id, ": ", sum(of_run), " download_log row(s), ", sum(gone),
      " naming a file that exists nowhere\n", sep = "")
  for (i in which(gone)) {
    cat("  ", device_label(log$device_serial[i]), "  ", basename(log$filepath[i]), "\n", sep = "")
  }
  if (!any(gone)) {
    cat("Nothing to remove.\n")
    return(invisible(0L))
  }
  if (dry_run) {
    cat("\nDry run - nothing changed. remove_unsent_downloads(dry_run = FALSE) to do it.\n")
    return(invisible(sum(gone)))
  }

  if (metadata_in_git()) commit_metadata("Uncommitted metadata, before removing unsent downloads")
  write_table("download_log", log[!gone, , drop = FALSE])
  if (metadata_in_git()) {
    metadata_sync(paste0("Removed ", sum(gone), " download_log rows of run ", run_id,
                         " whose files never reached Hugging Face"))
  }
  cat("✓ Removed ", sum(gone), " row(s). Update this file's APPLIED line.\n", sep = "")
  invisible(sum(gone))
}
