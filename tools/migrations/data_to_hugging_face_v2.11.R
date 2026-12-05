################################################################################
# data_to_hugging_face_v2.11.R
#
# APPLIED: not yet
#
# Moves the data root's four data folders into git, each a dataset of the
# VI-FLO organization on Hugging Face - see code/functions/data_git_functions.R:
#
#   internal/discrete      -> VI-FLO/vi-flo-engine-discrete
#   photos                 -> VI-FLO/vi-flo-engine-photos
#   internal/products      -> VI-FLO/vi-flo-engine-products
#   internal/device-data   -> VI-FLO/vi-flo-engine-device-data
#
# RUN ONCE on EACH machine, laptop first, after device_folders_v2.11.R:
#
#   - the first machine commits its files as they stand and pushes them -
#     about 2 GB, so a slow first push
#   - the second joins: what it has that the datasets lack is sent, what they
#     have that it lacks comes down. Joining never deletes and never
#     overwrites; a file both hold with different contents stops it, for a
#     person. Its products are replaced by what was published: only the
#     weekly job publishes products
#
# Box goes on carrying the data alongside, without the .git folders, until it
# is stopped. Nothing is deleted from Box.
#
# Before running it on a machine:
#   - git-xet installed (winget install git-xet, then git xet install)
#   - VI_FLO_HF_TOKEN in api_tokens.csv, loaded with set_api_tokens.py, and
#     RStudio restarted
#   - the data matching Box - it checks, and stops if not
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/data_to_hugging_face_v2.11.R"))
#   move_data_to_hugging_face()                  # dry run
#   move_data_to_hugging_face(dry_run = FALSE)   # does it
################################################################################

move_data_to_hugging_face <- function(dry_run = TRUE, keys = c("discrete", "photos", "products", "device-data"),
                                      check_box = TRUE) {

  #### Ready? ####
  if (!nzchar(Sys.getenv("VI_FLO_HF_TOKEN"))) {
    stop("VI_FLO_HF_TOKEN is not set - add it to api_tokens.csv, run set_api_tokens.py, ",
         "and restart RStudio", call. = FALSE)
  }
  xet <- suppressWarnings(tryCatch(system2("git", c("xet", "--version"), stdout = TRUE, stderr = TRUE),
                                   error = function(e) structure("", status = 1L)))
  if (!is.null(attr(xet, "status"))) {
    stop("git-xet is not installed - winget install git-xet, then git xet install, ",
         "then restart RStudio", call. = FALSE)
  }
  flat <- list.files(c(wds("device_zentra"), wds("device_hobo")), pattern = "_raw\\.[A-Za-z0-9]+$")
  if (length(flat) > 0) {
    stop(length(flat), " Product 1 file(s) are not in a device folder yet - run ",
         "device_folders_v2.11.R first", call. = FALSE)
  }

  if (check_box) {
    cat("Checking the data against Box (a few seconds)...\n")
    b <- box_data_state()
    if (!isTRUE(b$available)) stop("Box could not be checked - ", b$reason, call. = FALSE)
    root <- normalizePath(Sys.getenv("VI_FLO_DATA_ROOT"), winslash = "/")
    tops <- vapply(keys, function(k) substring(normalizePath(data_repo_dir(k), winslash = "/",
                                                             mustWork = FALSE), nchar(root) + 2), "")
    off <- unique(c(b$files_on_box, b$files_here, b$files_differ))
    off <- off[vapply(off, function(f) any(startsWith(f, paste0(tops, "/"))), logical(1))]
    if (length(off) > 0) {
      cat("\nThese differ between this machine and Box:\n")
      for (f in head(off, 20)) cat("  ", f, "\n", sep = "")
      stop("Pull and push with the sync tool first, then run this again", call. = FALSE)
    }
    cat("  the data matches Box\n")
  }

  #### Each dataset ####
  out <- vapply(keys, function(k) data_adopt(k, dry_run = dry_run), "")
  if (dry_run) {
    cat("\nDry run - nothing changed.\n")
  } else if (any(out == "stopped")) {
    cat("\n! Stopped on ", paste(keys[out == "stopped"], collapse = ", "), " - see above.\n", sep = "")
  } else {
    cat("\n✓ The data is on Hugging Face from this machine.\n")
  }
  invisible(out)
}
