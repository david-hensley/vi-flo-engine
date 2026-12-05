################################################################################
#  VI-FLO Metadata Manager - launcher
#
#  Double-clicking metadata-manager.Rproj opens RStudio here, and this file runs
#  automatically at session start, dropping you straight into the manager.
#
#  This folder exists ONLY to launch the manager. Do not edit code from this
#  project - open the engine repo normally for that, or you will land in the
#  menu every time you sit down to work.
################################################################################

setHook("rstudio.sessionInit", function(newSession) {

  engine_root <- Sys.getenv("VI_FLO_ENGINE_ROOT")

  if (!nzchar(engine_root) || !dir.exists(engine_root)) {
    cat("\nX VI_FLO_ENGINE_ROOT is not set, or does not exist.\n")
    cat("  Run setup_win.exe in the engine repo, then try again.\n\n")
    return(invisible(NULL))
  }

  source(file.path(engine_root, "code/functions/setup_functions.R"))

  # Discovers the function files rather than listing them, so a new one is
  # picked up here automatically
  load_all_functions(quiet = TRUE)

  cat("\n")

  # The other machine's metadata, before anything can be changed on an old
  # copy. A conflict asks; offline says so and opens
  if (exists("metadata_sync_on_opening")) {
    go <- tryCatch(metadata_sync_on_opening(ask = TRUE), error = function(e) {
      cat("  ! Could not sync the metadata: ", conditionMessage(e), "\n\n", sep = "")
      TRUE
    })
    if (!isTRUE(go)) return(invisible(NULL))
  }
  if (exists("data_sync_on_opening")) {
    tryCatch(data_sync_on_opening(), error = function(e) {
      cat("  ! Could not sync the data: ", conditionMessage(e), "\n\n", sep = "")
    })
  }

  # Whether this machine's data is behind Box, before anything can be changed
  # on a stale copy. Asks only when the two differ; a check that cannot run
  # says so and lets the menu open
  go <- tryCatch(launcher_box_check(), error = function(e) {
    cat("  ! Could not check against Box: ", conditionMessage(e), "\n\n", sep = "")
    TRUE
  })
  if (!isTRUE(go)) return(invisible(NULL))

  if (exists("print_validation_line")) try(print_validation_line(), silent = TRUE)
  metadata_manager()

}, action = "append")
