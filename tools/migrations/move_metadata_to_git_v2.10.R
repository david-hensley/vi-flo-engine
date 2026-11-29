################################################################################
# move_metadata_to_git_v2.10.R
#
# APPLIED: 2026-11-29, on the laptop; the desktop to follow
#
# Moves metadata/internal into git: from now on vi-flo-engine-metadata on
# GitHub carries it between machines, not Box. See
# code/functions/metadata_git_functions.R.
#
# RUN ONCE on EACH machine, laptop first:
#
#   - the first machine makes the repository's first commit, its tables as
#     they stand, and pushes it
#   - the second joins: whatever it has changed since the two last matched
#     through Box - the weekly job's download log, say - is committed on top
#     of what the first has pushed since
#
# From the moment a machine has run it, Box leaves that machine's
# metadata/internal alone, in the job, the launcher's check, start.R's check
# and the sync tool (2.4.0 on). A machine that has not run it goes on through
# Box, so the two move one at a time. Box's own copy of metadata/internal is
# deleted by hand once both have.
#
# Before running it, the machine's data must match Box - pull with the sync
# tool first. It checks, and stops if not.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/move_metadata_to_git_v2.10.R"))
#   move_metadata_to_git()                  # dry run: what would go into git
#   move_metadata_to_git(dry_run = FALSE)   # does it
################################################################################

move_metadata_to_git <- function(dry_run = TRUE) {
  repo <- metadata_repo()
  if (metadata_in_git(repo)) {
    cat("Already done on this machine - the metadata is in git.\n")
    return(invisible("already"))
  }

  #### This machine's metadata matches Box ####
  # The second machine's join compares its tables with the first commit,
  # which is Box as the first machine left it. Either machine behind Box
  # would read the difference as a change of its own
  cat("Checking this machine's metadata against Box (a few seconds)...\n")
  b <- box_data_state()
  if (!isTRUE(b$available)) {
    stop("Box could not be checked - ", b$reason, call. = FALSE)
  }
  rel <- metadata_rel_path(repo)
  off <- unique(c(b$files_on_box, b$files_here, b$files_differ))
  off <- off[startsWith(off, paste0(rel, "/")) &
               !grepl("/(backups|station_photos)/", paste0("/", off))]
  if (length(off) > 0) {
    cat("\nThese differ between this machine and Box:\n")
    for (f in off) cat("  ", f, "\n", sep = "")
    stop("Pull with the sync tool first, then run this again", call. = FALSE)
  }
  cat("  metadata matches Box\n")

  metadata_adopt(dry_run = dry_run)
}
