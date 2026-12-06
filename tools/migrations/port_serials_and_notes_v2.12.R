################################################################################
# port_serials_and_notes_v2.12.R
#
# APPLIED: not yet
#
# Adds two columns to zentra_ports.csv:
#   sensor_serial  the serial number ZentraCloud reports for the sensor on
#                  the port - filled here for the ports in use now
#   note           a note on a port, for whatever its sensor and depth do
#                  not say - added and changed in "Review a station's record"
#
# A column change: RUN ONCE, on one machine, AFTER v2.12 is tagged - it
# checks, and refuses before - and before the next weekly job. The other
# machine receives the result with its next metadata sync.
#
# Usage, after start.R:
#   source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"),
#                    "tools/migrations/port_serials_and_notes_v2.12.R"))
#   add_port_serials()                    # dry run: what it would fill
#   add_port_serials(dry_run = FALSE)     # does it, and commits
################################################################################

add_port_serials <- function(dry_run = TRUE, check_release = TRUE) {
  path <- file.path(metadata_repo(), "zentra_ports.csv")
  ports <- read.csv(path, colClasses = "character", na.strings = "", check.names = FALSE)
  if (all(c("sensor_serial", "note") %in% names(ports))) {
    cat("Already applied - zentra_ports.csv has sensor_serial and note.\n")
    return(invisible(NULL))
  }
  if (check_release) require_released_schema("zentra_ports")

  #### The serials ZentraCloud reports, for the ports in use ####
  meta <- read.csv(file.path(metadata_repo(), "device_metadata.csv"), colClasses = "character",
                   na.strings = "")
  sn <- meta$device_serial[match(ports$unique_id, meta$unique_id)]
  cloud <- tryCatch(attr(zc_device_details(), "ports"), error = function(e) {
    cat("! ZentraCloud could not be asked (", conditionMessage(e), ") -\n",
        "  the columns are added, the serials left empty; ports set up from now on get theirs.\n", sep = "")
    NULL
  })
  ports$sensor_serial <- NA_character_
  ports$note <- NA_character_
  in_use <- is.na(ports$valid_to) & !ports$status %in% c("defunct", "excluded")
  if (!is.null(cloud)) {
    at <- match(paste(sn, ports$port), paste(cloud$device_serial, cloud$port))
    found <- in_use & !is.na(at) & !is.na(cloud$sensor_serial[at])
    # Only where ZentraCloud's sensor is the one recorded - otherwise it is
    # something to look into, not to copy
    agree <- found & startsWith(cloud$sensor[at], sub(" .*$", "", ports$sensor))
    ports$sensor_serial[agree] <- cloud$sensor_serial[at[agree]]
    cat("Ports in use: ", sum(in_use), " - serial found for ", sum(agree), "\n", sep = "")
    differ <- which(found & !agree)
    for (i in differ) {
      cat("  ! ", sn[i], " port ", ports$port[i], ": recorded ", ports$sensor[i],
          ", ZentraCloud reports ", cloud$sensor[at[i]], " - left empty\n", sep = "")
    }
  }

  if (dry_run) {
    cat("\nDry run - nothing changed. add_port_serials(dry_run = FALSE) to do it.\n")
    return(invisible(ports))
  }

  if (metadata_in_git()) commit_metadata("Uncommitted metadata, before the port serials")
  write_table("zentra_ports", ports[, names(TABLE_SCHEMA$zentra_ports$columns)])
  if (metadata_in_git()) {
    commit_metadata(paste0("Ports gain sensor_serial and note: ", sum(!is.na(ports$sensor_serial)),
                           " serials from ZentraCloud"))
  }
  cat("✓ zentra_ports.csv has sensor_serial and note. Update this file's APPLIED line.\n")
  invisible(ports)
}
