################################################################################
# apply_moves.R - clear the old copies of recorded moves, here and on Box
#
# Unused since v2.12: Box stopped, and git carries moves itself. Nothing runs
# it; removed in v3 with the rest of Box's code. It was run by the sync tool
# after each Box pull and push, and by the weekly job; by hand, with start.R
# loaded:
#
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/apply_moves.R"))
#
# Acts only on data/moved_files.csv, and on a recorded file only when its
# bytes are the recorded ones and, for a move, the same bytes are at the new
# path - see code/functions/moved_files_functions.R. Add --dry-run to see
# what would go and change nothing.
################################################################################

if (!exists("apply_moved_files")) {
  engine <- Sys.getenv("VI_FLO_ENGINE_ROOT")
  if (!nzchar(engine)) stop("VI_FLO_ENGINE_ROOT is not set", call. = FALSE)
  source(file.path(engine, "code/functions/setup_functions.R"))
  load_all_functions(quiet = TRUE)
}
dry <- "--dry-run" %in% commandArgs(trailingOnly = TRUE)
out <- apply_moved_files(dry_run = dry)
if (length(c(out$here, out$box)) == 0 && length(out$left) == 0 && out$box_checked) {
  cat("  Moved files: nothing to clear\n")
}
