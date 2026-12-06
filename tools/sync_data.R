################################################################################
# sync_data.R - the data and the metadata, in step with the cloud
#
# Run by VI-FLO Tools' "Data and metadata" tick box. The same sync start.R
# and the metadata manager run: the metadata with GitHub, each dataset with
# Hugging Face, both ways. Ends with one line the tool reads:
#
#   SYNC: ok         everything sent and received
#   SYNC: problems   something was not - named above it
#
#   Rscript tools/sync_data.R
################################################################################

engine <- Sys.getenv("VI_FLO_ENGINE_ROOT")
if (!nzchar(engine)) {
  cat("! VI_FLO_ENGINE_ROOT is not set - run setup_win.exe\nSYNC: problems\n")
  quit(status = 1)
}
source(file.path(engine, "code", "functions", "setup_functions.R"))
load_all_functions(quiet = TRUE)

message <- paste0("Synced by VI-FLO Tools on ", Sys.info()[["nodename"]])
results <- c(list(metadata = metadata_sync(message)), data_sync_all(message, quiet = FALSE))
statuses <- vapply(results, function(r) if (is.null(r$status)) "failed" else r$status, character(1))
fine <- statuses %in% c("ok", "not_in_git")

cat(if (all(fine)) "SYNC: ok\n" else "SYNC: problems\n")
quit(status = if (all(fine)) 0 else 1)
