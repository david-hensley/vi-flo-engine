################################################################################
# repair_event_entry_dates_v2.10.R
#
# APPLIED: 2026-11-28, on the laptop - 4 of 10 re-dated (fb2_vwc1, fb1_weather,
#          dor1_weather, tr1_weather). Rows 92, 114, 118, 119, 126 and 128 were
#          skipped: in those the device table, not the entry, looks wrong,
#          and they are left as they are. Validation checks only entries
#          logged from 28 November 2026 on (EVENT_ENTRY_CHECKED_FROM), so they
#          are not reported. Run again, this lists those six - skip them
#
# Re-dates maintenance log entries that record a deployment starting or ending
# - a replacement, an addition, a removal, a relocation, a decommissioning, a
# reactivation, an establishment - so each carries the day the device table
# gives that start or end.
#
# Until November 2026 a replacement was dated by when it was saved, and the
# migration that re-dated the device rows (migrate_retired_dates.R) left their
# log entries behind: Dorothea Weather's swap of 29 October 2026 sat in the
# log under the 30th, the day it was logged. The device table is the one
# Product 2 reads, and the one the earlier repair checked, so it is taken as
# right and the entry follows it. validate_metadata() now checks this
# (EVENT_ENTRY_DATE) for entries logged from 28 November 2026 on, and a save
# that would add such an entry is refused.
#
# Only field_visit_date changes; every other column of every entry is left as
# it was. The log is backed up by the data layer before it is written.
#
# A disagreement can mean the device table is the one that is wrong. The dry
# run lists every one, with both dates, so that can be judged first: an entry
# to leave alone is given by its row number in `skip`, and the device table is
# then corrected by hand ("Correct device details") instead.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/repair_event_entry_dates_v2.10.R"))
#   repair_event_entry_dates()                       # dry run: lists them
#   repair_event_entry_dates(dry_run = FALSE)        # re-dates them all
#   repair_event_entry_dates(dry_run = FALSE, skip = c(12, 40))   # all but those
################################################################################

repair_event_entry_dates <- function(dry_run = TRUE, skip = NULL) {

  maint <- read_table("maintenance_log")
  meta <- load_zentra_metadata()
  off <- event_entry_mismatches(maint, meta)

  cat("\nEvent entries dated differently from the deployment they record",
      if (dry_run) "  (dry run)", "\n\n", sep = "")
  if (nrow(off) == 0) {
    cat("  None - every event entry agrees with the device table. Nothing to do.\n\n")
    return(invisible(off))
  }

  name <- meta$device_name[match(off$unique_id, meta$unique_id)]
  for (i in seq_len(nrow(off))) {
    cat(sprintf("  row %-4d %-14s %-22s %s -> %s   %s%s\n", off$row[i], off$station_id[i],
                off$action_type[i], format(off$field_visit_date[i]), format(off$expected[i]),
                ifelse(is.na(name[i]), off$unique_id[i], name[i]),
                if (off$row[i] %in% skip) "   (skipped)" else ""))
  }
  fix <- off[!off$row %in% skip, , drop = FALSE]
  cat("\n  ", nrow(fix), " to re-date", if (length(skip)) paste0(", ", sum(off$row %in% skip), " skipped"),
      "\n", sep = "")

  if (dry_run) {
    cat("\nDry run - nothing written. repair_event_entry_dates(dry_run = FALSE) to re-date them,\n")
    cat("or add skip = c(...) with the row numbers of any to leave alone.\n\n")
    return(invisible(off))
  }
  if (nrow(fix) == 0) {
    cat("\nNothing to re-date.\n\n")
    return(invisible(off))
  }

  maint$field_visit_date[fix$row] <- fix$expected
  ok <- write_table("maintenance_log", maint, intent = "re-dating event entries to their deployments")
  if (!isTRUE(ok)) stop("The maintenance log was not written - nothing changed.", call. = FALSE)

  #### Verify ####
  left <- event_entry_mismatches(read_table("maintenance_log", remember = FALSE), meta)
  still <- left[!left$row %in% skip, , drop = FALSE]
  cat("\n  ✓ ", nrow(fix), " entr", if (nrow(fix) == 1) "y" else "ies", " re-dated\n", sep = "")
  cat("  Checked: ", nrow(still), " left disagreeing",
      if (length(skip)) paste0(" (", sum(left$row %in% skip), " skipped, as asked)"), "\n\n", sep = "")
  if (nrow(still) > 0) stop("Some entries still disagree - see above.", call. = FALSE)
  invisible(fix)
}
