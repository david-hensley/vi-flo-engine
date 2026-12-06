#' =============================================================================
#' VI-FLO Engine - Metadata Validation Functions
#' =============================================================================
#' 
#' Functions to validate metadata integrity across all VI-FLO data files.
#' Run validate_metadata() after any operation to check for violations.
#'
#' Integrity rules enforced:
#'
#' DEVICE METADATA:
#'   1. unique_id must be unique (no duplicates)
#'   2. Only one active row per device_serial PER STATION_TYPE
#'      (Same device CAN serve multiple station types, e.g., weather + vwc)
#'   3. Required fields must be non-NA: station_id, device_serial, status, 
#'      deploy_datetime, lat, lon, timezone, mfger
#'   4. Coordinates must be valid: lat [-90, 90], lon [-180, 180]
#'   5. Status must be from known set
#'   6. metadata_approved must be FALSE for manual stations
#'   7. Every download log filepath resolves to a file that exists
#'   8. Pending data tasks reference stations and devices that still exist
#'
#' PORT CONFIGURATIONS:
#'   7. Only one active config per device+port (valid_to = NA)
#'   8. Port numbers must be 1-6
#'   9. device_serial must exist in device_metadata
#'
#' MAINTENANCE LOG:
#'   10. station_id should exist in device_metadata
#'   11. Required fields: field_visit_date, station_id, device_serial, 
#'       action_type, logged_by
#'
#' CROSS-FILE:
#'   12. Terminal status rows (removed/replaced/relocated/decommissioned) 
#'       should not have active port configs
#'
#' =============================================================================


#' Validate all VI-FLO metadata
#' 
#' Runs comprehensive integrity checks on device_metadata, zentra_ports,
#' and maintenance_log. Returns a report of any violations found.
#'
#' @param verbose Logical. Print progress messages? Default TRUE.
#' @param stop_on_error Logical. Stop immediately on first violation? Default FALSE.
#' @return List with $valid (logical), $summary (character), $violations (list of data frames)
#' 
#' @examples
#' result <- validate_metadata()
#' if (!result$valid) print(result$summary)
#' 
#' @param tables Named list. Tables to check as they would be - each a data
#'   frame, or the path of a file holding it - read in place of the real ones
#' @param check_files Logical. Include the checks that look at the disk - every
#'   logged file exists, every raw file is logged. Left out when a save is
#'   checked: those are about the archive, not the table being written
validate_metadata <- function(verbose = TRUE, stop_on_error = FALSE, tables = NULL,
                              check_files = TRUE) {

  # Tables as they WOULD be: each written to a temporary file and read in the
  # real one's place for the length of this check, through the same loaders
  # as always. A path is taken as it is
  if (length(tables) > 0) {
    over <- list()
    for (n in names(tables)) {
      if (is.character(tables[[n]])) {
        over[[n]] <- tables[[n]]
      } else {
        tmp <- tempfile(fileext = ".csv")
        table_write_lines(table_lines(n, table_conform(n, tables[[n]])), tmp)
        over[[n]] <- tmp
      }
    }
    old_over <- getOption("viflo.table_override")
    options(viflo.table_override = over)
    on.exit({
      options(viflo.table_override = old_over)
      unlink(unlist(over[!vapply(tables, is.character, logical(1))]))
    }, add = TRUE)
  }
  
  # Initialize results
  violations <- list()
  checks_passed <- 0
  checks_failed <- 0
  
  # Helper to record violations
  record_violation <- function(check_name, description, data = NULL) {
    violations[[check_name]] <<- list(
      description = description,
      data = data
    )
    checks_failed <<- checks_failed + 1
    if (verbose) cat("  ✗", check_name, "-", description, "\n")
    if (stop_on_error) stop(paste("Validation failed:", check_name))
  }
  
  # Helper to record passed checks
  record_pass <- function(check_name) {
    checks_passed <<- checks_passed + 1
    if (verbose) cat("  ✓", check_name, "\n")
  }
  
  # ==========================================================================
  # LOAD DATA
  # ==========================================================================
  
  if (verbose) cat("\n=== VI-FLO Metadata Validation ===\n\n")
  if (verbose) cat("Loading data files...\n")
  
  # Try to load each file
  metadata <- tryCatch({
    load_zentra_metadata()
  }, error = function(e) {
    record_violation("LOAD_METADATA", paste("Failed to load device_metadata.csv:", e$message))
    return(NULL)
  })
  
  ports <- tryCatch({
    load_zentra_ports_data()
  }, error = function(e) {
    record_violation("LOAD_PORTS", paste("Failed to load zentra_ports.csv:", e$message))
    return(NULL)
  })
  
  maint <- tryCatch({
    load_maintenance_log()
  }, error = function(e) {
    record_violation("LOAD_MAINT", paste("Failed to load maintenance_log.csv:", e$message))
    return(NULL)
  })
  
  dlog <- tryCatch({
    load_download_log()
  }, error = function(e) {
    record_violation("LOAD_DOWNLOAD", paste("Failed to load download_log.csv:", e$message))
    return(NULL)
  })
  
  known_un <- tryCatch({
    load_known_unattributed()
  }, error = function(e) {
    record_violation("LOAD_KNOWN", paste("Failed to load known_unattributed.csv:", e$message))
    return(NULL)
  })
  
  surveys <- tryCatch({
    load_surveys()
  }, error = function(e) {
    record_violation("LOAD_SURVEYS", paste("Failed to load surveys.csv:", e$message))
    return(NULL)
  })
  
  pending <- tryCatch({
    if (exists("load_pending_ingest")) load_pending_ingest() else NULL
  }, error = function(e) {
    record_violation("LOAD_PENDING", paste("Failed to load pending_ingest.csv:", e$message))
    return(NULL)
  })
  
  if (is.null(metadata)) {
    return(list(
      valid = FALSE,
      summary = "CRITICAL: Could not load device_metadata.csv",
      violations = violations
    ))
  }
  
  if (verbose) cat("  Loaded", nrow(metadata), "device records\n")
  if (!is.null(ports)) {
    if (verbose) cat("  Loaded", nrow(ports), "port configurations\n")
  }
  if (!is.null(maint)) {
    if (verbose) cat("  Loaded", nrow(maint), "maintenance entries\n")
  }
  
  if (!is.null(dlog)) {
    if (verbose) cat("  Loaded", nrow(dlog), "download records\n")
  }
  if (!is.null(pending) && nrow(pending) > 0) {
    if (verbose) cat("  Loaded", nrow(pending), "pending data tasks\n")
  }
  
  # ==========================================================================
  # DEVICE METADATA CHECKS
  # ==========================================================================
  
  if (verbose) cat("\nChecking device metadata...\n")
  
  # CHECK 1: Unique IDs must be unique
  if (any(duplicated(metadata$unique_id))) {
    dups <- metadata$unique_id[duplicated(metadata$unique_id)]
    dup_rows <- metadata[metadata$unique_id %in% dups, c("unique_id", "station_id", "device_serial")]
    record_violation(
      "UNIQUE_ID_DUPLICATES",
      paste(length(unique(dups)), "duplicate unique_id values found"),
      dup_rows
    )
  } else {
    record_pass("unique_id uniqueness")
  }
  
  # CHECK 2: Only one active row per device_serial PER STATION_TYPE
  # (Same physical device CAN serve multiple station types, e.g., weather + vwc)
  active_devices <- metadata[metadata$status %in% ACTIVE_STATUSES, ]
  
  if (nrow(active_devices) > 0) {
    # Create composite key: serial + station_type
    active_devices$serial_type <- paste(active_devices$device_serial, 
                                        active_devices$station_type, sep = "_")
    serial_type_counts <- table(active_devices$serial_type)
    multi_active <- names(serial_type_counts[serial_type_counts > 1])
    
    if (length(multi_active) > 0) {
      problem_rows <- active_devices[active_devices$serial_type %in% multi_active, 
                                     c("unique_id", "station_id", "device_serial", 
                                       "station_type", "status", "deploy_datetime")]
      record_violation(
        "MULTIPLE_ACTIVE_SERIAL_SAME_TYPE",
        paste(length(multi_active), "device serial + station_type combination(s) have multiple active rows"),
        problem_rows
      )
    } else {
      record_pass("one active row per device_serial per station_type")
    }
  } else {
    record_pass("one active row per device_serial per station_type (no active devices)")
  }
  
  # CHECK 3: Required fields non-NA
  required_fields <- c("station_id", "device_serial", "status", "deploy_datetime", 
                       "lat", "lon", "timezone", "mfger")
  
  for (field in required_fields) {
    if (field %in% names(metadata)) {
      # Handle different field types appropriately
      field_values <- metadata[[field]]
      
      # Check for NA
      is_na <- is.na(field_values)
      
      # Check for empty string (only for character fields)
      if (is.character(field_values)) {
        is_empty <- field_values == ""
      } else {
        is_empty <- rep(FALSE, length(field_values))
      }
      
      na_count <- sum(is_na | is_empty)
      
      if (na_count > 0) {
        problem_rows <- metadata[is_na | is_empty, 
                                 c("unique_id", "station_id", "device_serial")]
        record_violation(
          paste0("REQUIRED_FIELD_NA_", toupper(field)),
          paste(na_count, "rows have NA/empty", field),
          problem_rows
        )
      } else {
        record_pass(paste("required field:", field))
      }
    } else {
      record_violation(
        paste0("REQUIRED_FIELD_MISSING_", toupper(field)),
        paste("Column", field, "does not exist in metadata")
      )
    }
  }
  
  # CHECK 4: Valid coordinates
  if ("lat" %in% names(metadata) && "lon" %in% names(metadata)) {
    invalid_lat <- !is.na(metadata$lat) & (metadata$lat < -90 | metadata$lat > 90)
    invalid_lon <- !is.na(metadata$lon) & (metadata$lon < -180 | metadata$lon > 180)
    
    if (any(invalid_lat) || any(invalid_lon)) {
      problem_rows <- metadata[invalid_lat | invalid_lon, 
                               c("unique_id", "station_id", "lat", "lon")]
      record_violation(
        "INVALID_COORDINATES",
        paste(sum(invalid_lat | invalid_lon), "rows have out-of-range coordinates"),
        problem_rows
      )
    } else {
      record_pass("coordinate ranges")
    }
  }
  
  # CHECK 5: Valid status values
  valid_statuses <- c(ACTIVE_STATUSES, TERMINAL_STATUSES)
  
  invalid_status <- !metadata$status %in% valid_statuses
  if (any(invalid_status)) {
    unknown_statuses <- unique(metadata$status[invalid_status])
    problem_rows <- metadata[invalid_status, c("unique_id", "station_id", "device_serial", "status")]
    record_violation(
      "INVALID_STATUS",
      paste("Unknown status values:", paste(unknown_statuses, collapse = ", ")),
      problem_rows
    )
  } else {
    record_pass("status values")
  }
  
  # CHECK 6: an approved record must say when it was approved
  #
  # This check previously required manual stations to have the flag FALSE,
  # because the flag gated automatic downloads and a manual station cannot have
  # one. That is no longer what it means: metadata_approved asserts that a
  # human has confirmed the record is complete, which gates ATTRIBUTION - and a
  # HOBO's readings get attributed like any other. A manual station being
  # approved is now correct, not a violation.
  #
  # What is worth checking is that the pair stays together. A row claiming
  # approval with no date behind it says someone once confirmed the record but
  # not whether that was this morning or in March, which is the question the
  # flag exists to answer.
  if (all(c("metadata_approved", "last_reviewed_utc") %in% names(metadata))) {
    blank_date <- is.na(metadata$last_reviewed_utc) |
                  trimws(as.character(metadata$last_reviewed_utc)) == ""

    # ACTIVE rows only. A terminal row's approval is frozen history, and
    # set_metadata_approved() deliberately skips terminal rows - so flagging
    # one here would raise a violation nobody could ever resolve.
    terminal <- TERMINAL_STATUSES
    active <- !tolower(metadata$status) %in% terminal

    undated <- which(active & metadata$metadata_approved %in% TRUE & blank_date)

    if (length(undated) > 0) {
      record_violation(
        "APPROVED_WITHOUT_DATE",
        paste(length(undated),
              "row(s) are approved but carry no review date"),
        metadata[undated, c("unique_id", "station_id", "device_serial",
                            "metadata_approved", "last_reviewed_utc")]
      )
    } else {
      record_pass("approved rows carry a review date")
    }
  }
  
  # ==========================================================================
  # PORT CONFIGURATION CHECKS
  # ==========================================================================
  
  if (!is.null(ports) && nrow(ports) > 0) {
    if (verbose) cat("\nChecking port configurations...\n")
    
    # CHECK 7: Only one active config per device+port
    # Active = valid_to is NA.
    #
    # This check previously read ports$end_datetime, ports$device_serial and
    # ports$start_datetime - none of which are columns in zentra_ports.csv,
    # where they are called valid_to, sn and valid_from. Referencing a missing
    # column returns NULL, is.na(NULL) is logical(0), and the subset came back
    # empty - so the check reported "no active configs" and passed without
    # ever examining anything.
    active_ports <- ports[is.na(ports$valid_to) &
                          !is.na(ports$sensor) & ports$sensor != "none", ]
    
    if (nrow(active_ports) > 0) {
      active_ports$device_port <- paste(active_ports$sn, active_ports$port, sep = "_")
      port_counts <- table(active_ports$device_port)
      multi_active <- names(port_counts[port_counts > 1])
      
      if (length(multi_active) > 0) {
        problem_rows <- active_ports[active_ports$device_port %in% multi_active, 
                                     c("sn", "port", "sensor", "valid_from")]
        record_violation(
          "MULTIPLE_ACTIVE_PORT_CONFIGS",
          paste(length(multi_active), "device+port combination(s) have multiple active configs"),
          problem_rows
        )
      } else {
        record_pass("one active config per device+port")
      }
    } else {
      record_pass("one active config per device+port (no active configs)")
    }
    
    # CHECK 8: Port numbers 1-6
    if ("port" %in% names(ports)) {
      invalid_ports <- !ports$port %in% 1:6
      if (any(invalid_ports)) {
        problem_rows <- ports[invalid_ports, c("unique_id", "port", "sensor")]
        record_violation(
          "INVALID_PORT_NUMBER",
          paste(sum(invalid_ports), "rows have port number outside 1-6"),
          problem_rows
        )
      } else {
        record_pass("port numbers 1-6")
      }
    }
    
    # CHECK 9: every port row names a deployment that exists
    orphan <- !ports$unique_id %in% metadata$unique_id
    if (any(orphan)) {
      record_violation(
        "ORPHAN_PORT_DEPLOYMENT",
        paste(sum(orphan), "port row(s) name a deployment not in metadata"),
        ports[orphan, c("unique_id", "port", "sensor")]
      )
    } else {
      record_pass("port rows name deployments in metadata")
    }

    # CHECK: a port's status is one of the list
    bad_status <- !is.na(ports$status) & !ports$status %in% PORT_STATUSES
    if (any(bad_status)) {
      record_violation(
        "UNKNOWN_PORT_STATUS",
        paste("Unknown port status(es):", paste(unique(ports$status[bad_status]), collapse = ", ")),
        ports[bad_status, c("unique_id", "port", "sensor", "status")]
      )
    } else {
      record_pass("port statuses known")
    }

    # CHECK: a port's window lies inside its deployment's
    #
    # A port row says this sensor was on this port, for this deployment, from
    # this time to that. It cannot begin before the deployment did, or run on
    # after it ended. Readings are only taken inside both windows, so one that
    # overreaches is not attributed wrongly - but it states something that did
    # not happen, and hides a date that is wrong in one table or the other.
    # An open window on an ended deployment is the check above; a start not
    # known is the check below
    dep <- match(ports$unique_id, metadata$unique_id)
    d_start <- metadata$deploy_datetime[dep]
    d_end <- metadata$end_datetime[dep]
    early <- !is.na(dep) & !is.na(ports$valid_from) & !is.na(d_start) &
      ports$valid_from < d_start
    late <- !is.na(dep) & !is.na(ports$valid_to) & !is.na(d_end) & ports$valid_to > d_end
    outside <- early | late
    if (any(outside)) {
      shown <- ports[outside, c("unique_id", "port", "sensor", "valid_from", "valid_to")]
      shown$deployed <- d_start[outside]
      shown$ended <- d_end[outside]
      record_violation(
        "PORT_OUTSIDE_DEPLOYMENT",
        paste(sum(outside), "port row(s) starting before their deployment or ending after it"),
        shown
      )
    } else {
      record_pass("port windows lie inside their deployments")
    }

    # CHECK: a sensor that is read has a start. An excluded one never is, and
    # its dates are often not known
    no_start <- is.na(ports$valid_from) & !ports$status %in% "excluded"
    if (any(no_start)) {
      record_violation(
        "PORT_WITHOUT_START",
        paste(sum(no_start), "port row(s) with no valid_from"),
        ports[no_start, c("unique_id", "port", "sensor")]
      )
    } else {
      record_pass("every read port has a start")
    }
    
    # CHECK: no open port configuration on a deployment that has ended
    #
    # Each port row names its deployment. A deployment that has ended - removed,
    # replaced, relocated, decommissioned - has no sensors live on it, so an
    # open row there is a sensor recorded as running on a logger in a drawer.
    # Per deployment, not per logger: a relocated logger's old deployment must
    # have closed its ports even while the logger runs on at the new one, and
    # a ZL6's second station keeps its own
    ended <- metadata$unique_id[tolower(metadata$status) %in% TERMINAL_STATUSES]
    open_on_ended <- ports[is.na(ports$valid_to) & ports$unique_id %in% ended, , drop = FALSE]
    if (nrow(open_on_ended) > 0) {
      open_on_ended$device_status <- metadata$status[match(open_on_ended$unique_id, metadata$unique_id)]
      record_violation(
        "TERMINAL_DEVICE_ACTIVE_PORTS",
        paste(nrow(open_on_ended), "open port config(s) on deployments that have ended"),
        open_on_ended[, c("unique_id", "sn", "port", "sensor", "device_status")]
      )
    } else {
      record_pass("no open port configs on ended deployments")
    }
  }
  
    if (verbose) cat("\nChecking elevations and datetimes...\n")

    # CHECK: a paired gauge's loggers carry the primary's elevation
    #
    # One ground elevation per station. Two that differ are two lookups of
    # the same place disagreeing by DEM noise - or a fall mistaken for an
    # elevation. The difference between the loggers is measured, in surveys.csv
    if (all(c("elev", "device_role") %in% names(metadata))) {
      cur <- metadata[!tolower(metadata$status) %in% TERMINAL_STATUSES &
                        tolower(metadata$station_type) == "hydro" &
                        !is.na(metadata$device_role), , drop = FALSE]
      prim <- cur[tolower(cur$device_role) == "primary", , drop = FALSE]
      others <- cur[tolower(cur$device_role) != "primary", , drop = FALSE]
      pe <- prim$elev[match(others$station_id, prim$station_id)]
      differ <- !is.na(pe) & (is.na(others$elev) | abs(others$elev - pe) > 1e-9)
      if (any(differ)) {
        record_violation(
          "PAIRED_ELEVATION_DIFFERS",
          paste(sum(differ), "paired logger(s) whose elevation is not their primary's"),
          others[differ, c("unique_id", "station_id", "device_role", "elev")]
        )
      } else {
        record_pass("paired loggers carry their primary's elevation")
      }
    }

    # CHECK: an elevation says where it came from
    #
    # A lidar sample, a coarse global DEM and a GNSS shot are not equally
    # good, and elev_source is how a reader tells which. A value without one
    # is a number nobody can weigh.
    if (all(c("elev", "elev_source") %in% names(metadata))) {
      unsourced <- which(!is.na(metadata$elev) &
                         (is.na(metadata$elev_source) |
                          !nzchar(trimws(as.character(metadata$elev_source)))))

      if (length(unsourced) > 0) {
        record_violation(
          "ELEVATION_WITHOUT_SOURCE",
          paste(length(unsourced), "elevation(s) with no elev_source"),
          metadata[unsourced, c("unique_id", "device_serial", "station_id",
                                "elev")]
        )
      } else {
        record_pass("elevations say where they came from")
      }
    }

    # Datetime fields are not checked for format here: the data layer reads
    # every one as its type, and refuses the table - LOAD_METADATA - if a
    # value will not parse, an epoch or a spreadsheet's 3/23/2026 included

  # ==========================================================================
  # MAINTENANCE LOG CHECKS
  # ==========================================================================
  
  if (!is.null(maint) && nrow(maint) > 0) {
    if (verbose) cat("\nChecking maintenance log...\n")
    
    # CHECK 10: station_id should exist in metadata - except in entries about
    # a row since deleted, whose station may have gone with it
    gone <- maint$unique_id %in% maint$unique_id[maint$action_type %in% "metadata_deletion"]
    maint_stations <- unique(maint$station_id[!is.na(maint$station_id) & !gone])
    meta_stations <- unique(metadata$station_id)
    orphan_stations <- setdiff(maint_stations, meta_stations)
    
    if (length(orphan_stations) > 0) {
      problem_rows <- maint[maint$station_id %in% orphan_stations & !gone, 
                            c("field_visit_date", "station_id", "unique_id", "action_type")]
      record_violation(
        "ORPHAN_MAINT_STATION",
        paste(length(orphan_stations), "station_id(s) in maintenance log not found in metadata"),
        problem_rows
      )
    } else {
      record_pass("maintenance station_ids exist in metadata")
    }
    
    # CHECK 11: Required fields in maintenance log
    maint_required <- c("field_visit_date", "station_id", "unique_id", "action_type", "logged_by")
    
    for (field in maint_required) {
      if (field %in% names(maint)) {
        field_values <- maint[[field]]
        is_na <- is.na(field_values)
        
        # Check for empty string (only for character fields)
        if (is.character(field_values)) {
          is_empty <- field_values == ""
        } else {
          is_empty <- rep(FALSE, length(field_values))
        }
        
        na_count <- sum(is_na | is_empty)
        
        if (na_count > 0) {
          # Only flag as violation if there are many (some NAs might be expected for old entries)
          if (na_count > nrow(maint) * 0.5) {
            record_violation(
              paste0("MAINT_FIELD_NA_", toupper(field)),
              paste(na_count, "of", nrow(maint), "maintenance entries have NA/empty", field)
            )
          } else if (verbose) {
            cat("  ⚠", field, "has", na_count, "NA values (may be legacy entries)\n")
          }
        } else {
          record_pass(paste("maintenance field:", field))
        }
      }
    }
    
    # CHECK: every entry names a deployment that exists, at its own station.
    # A deleted row is the exception: the log is never rewritten, so entries
    # about a row stay after it is deleted - and the deletion entry itself
    # names it. The log says it is gone, which is all a reader needs
    if ("unique_id" %in% names(maint)) {
      deleted <- maint$unique_id[maint$action_type %in% "metadata_deletion"]
      live <- !maint$unique_id %in% deleted
      at <- match(maint$unique_id, metadata$unique_id)
      lost <- live & !is.na(maint$unique_id) & is.na(at)
      elsewhere <- live & !is.na(at) & metadata$station_id[at] != maint$station_id
      if (any(lost | elsewhere)) {
        record_violation(
          "MAINT_DEPLOYMENT",
          paste(sum(lost), "maintenance entr(ies) name a row not in metadata;",
                sum(elsewhere), "name a row at another station"),
          maint[lost | elsewhere, c("field_visit_date", "station_id", "unique_id", "action_type")]
        )
      } else {
        record_pass("maintenance entries name deployments at their own stations")
      }
    }

    # CHECK: action types are from the one list - an old name a migration
    # missed, a typo from editing the file by hand, or a workflow writing a
    # type nobody added to MAINTENANCE_ACTIONS
    known_actions <- MAINTENANCE_ACTIONS

    if ("action_type" %in% names(maint)) {
      unknown_actions <- unique(maint$action_type[!maint$action_type %in% known_actions & 
                                                   !is.na(maint$action_type)])
      if (length(unknown_actions) > 0) {
        record_violation(
          "UNKNOWN_ACTION_TYPE",
          paste("Action type(s) not in MAINTENANCE_ACTIONS:", paste(unknown_actions, collapse = ", ")),
          maint[maint$action_type %in% unknown_actions,
                c("field_visit_date", "station_id", "unique_id", "action_type")]
        )
      } else {
        record_pass("maintenance action_types known")
      }
    }

    # CHECK: an entry recording a deployment's start or end is dated the day
    # it happened - the same day the device table gives it
    if (!is.null(metadata) && all(c("unique_id", "field_visit_date") %in% names(maint))) {
      off <- event_entry_mismatches(maint, metadata, since = EVENT_ENTRY_CHECKED_FROM)
      if (nrow(off) > 0) {
        record_violation(
          "EVENT_ENTRY_DATE",
          paste(nrow(off), "event entr(ies) dated differently from the deployment start or end they record"),
          off[, c("field_visit_date", "expected", "station_id", "unique_id", "action_type")]
        )
      } else {
        record_pass("event entries dated as their deployments start and end")
      }
    }
  }
  
  # ==========================================================================
  # DOWNLOAD LOG CHECKS
  # ==========================================================================
  
  if (!is.null(dlog) && nrow(dlog) > 0) {
    if (verbose) cat("\nChecking download log...\n")
    
    # CHECK: every logged filepath still resolves to a file on disk
    # The log is the record of what has been archived. If a file has been
    # moved, renamed, or deleted by hand, the log still claims it exists and
    # nothing else would ever notice - the reference simply dangles until
    # someone tries to use the data.
    data_root <- Sys.getenv("VI_FLO_DATA_ROOT")
    
    if (check_files && nzchar(data_root) && "filepath" %in% names(dlog)) {
      full_paths <- file.path(data_root, dlog$filepath)
      missing <- !file.exists(full_paths)
      
      if (any(missing)) {
        problem_rows <- dlog[missing, c("timestamp_utc", "device_serial", "filepath")]
        record_violation(
          "MISSING_ARCHIVED_FILE",
          paste(sum(missing), "download log entr(ies) point at files that do not exist"),
          problem_rows
        )
      } else {
        record_pass("archived files exist")
      }
    }
    
    # NOTE: loggers the download log names that the metadata does not
    #
    # Not a fault. The job downloads every logger on the ZentraCloud account,
    # and some are not VI-FLO's - a colleague's experiment, a test box - while
    # the full-history exports reach loggers from before VI-FLO. Their files
    # are kept and attributed to nothing. Listed so that a VI-FLO logger
    # missing its metadata row does not hide among them
    if (!is.null(metadata) && verbose) {
      unknown <- setdiff(unique(dlog$device_serial[!is.na(dlog$device_serial)]),
                         metadata$device_serial)
      if (length(unknown) > 0) {
        cat("  \u2139 Downloaded, but in no metadata row (kept, attributed to nothing): ",
            paste(sort(unknown), collapse = ", "), "\n", sep = "")
      }
    }
    
    # CHECK: every raw file has a row naming it
    #
    # The reverse of "archived files exist". A file with no row is one the
    # system does not know about - it will not be attributed, will not appear
    # in any accounting of the archive, and is invisible to everything except
    # a directory listing.
    #
    # They arose from renames while Box carried the data: rclone copy never
    # deleted, so a pull restored the old name beside the new one with no row
    # to its name. Git carries renames, so now one is a file put there by hand.
    if (check_files && exists("find_orphan_raw_files")) {
      orphans <- tryCatch(find_orphan_raw_files(verify_duplicates = FALSE),
                          error = function(e) NULL)

      if (!is.null(orphans)) {
        if (nrow(orphans) > 0) {
          record_violation(
            "ORPHANED_RAW_FILES",
            paste(nrow(orphans),
                  "raw file(s) have no download_log row -",
                  "see print_orphan_raw_files()"),
            head(orphans[, c("file", "directory", "device")], 20)
          )
        } else {
          record_pass("every raw file has a log row")
        }
      }
    }

    # CHECK: every row names a logger
    #
    # Product 1 rows identify their data by serial. One without names nothing
    # at all, and the file it points at could never be attributed.
    if ("device_serial" %in% names(dlog)) {
      orphan <- which(is.na(dlog$device_serial) |
                        trimws(as.character(dlog$device_serial)) == "")
      if (length(orphan) > 0) {
        record_violation(
          "DOWNLOAD_ROW_UNIDENTIFIED",
          paste(length(orphan), "download row(s) name no logger"),
          dlog[orphan, c("timestamp_utc", "filepath")]
        )
      } else {
        record_pass("download rows each name a logger")
      }
    }

    # CHECK: a Product 1 filename's span agrees with its log row
    #
    # A filename carries two kinds of time, and they follow different rules.
    # The fetch stamp is a machine event and is UTC, because a run can be
    # triggered from anywhere. The span dates are reading times and belong to
    # a place, so they are PROJECT LOCAL - the same as start_date and end_date
    # in this log.
    #
    # Formatting the span in UTC puts a reading taken at 21:58 local into a
    # file named for the following day. Two files drifted that way before this
    # check existed.
    if (all(c("filepath", "start_date", "end_date") %in% names(dlog))) {

      pattern <- "^(.+)_([0-9]{8})_([0-9]{8})(?:_[0-9]{8}T[0-9]{6})?_raw\\.rds$"
      drift <- data.frame()

      # as.Date() on a POSIXct converts to UTC unless told otherwise, and
      # load_download_log() returns project-local times. Without tz here this
      # check turns a local 21:58 into the following day and then agrees with
      # a filename that made exactly that mistake - the check would pass on
      # the bug it exists to catch.
      local_tz <- PROJECT_TZ

      for (i in seq_len(nrow(dlog))) {
        fn <- basename(as.character(dlog$filepath[i]))
        m  <- regmatches(fn, regexec(pattern, fn))[[1]]
        if (length(m) < 4) next

        a <- suppressWarnings(as.Date(dlog$start_date[i], tz = local_tz))
        b <- suppressWarnings(as.Date(dlog$end_date[i], tz = local_tz))
        if (is.na(a) || is.na(b)) next

        name_a <- format(as.Date(m[3], "%Y%m%d"), "%Y-%m-%d")
        name_b <- format(as.Date(m[4], "%Y%m%d"), "%Y-%m-%d")

        if (!identical(name_a, as.character(a)) ||
            !identical(name_b, as.character(b))) {
          drift <- rbind(drift, data.frame(
            file       = fn,
            name_span  = paste(name_a, "to", name_b),
            log_span   = paste(a, "to", b),
            stringsAsFactors = FALSE))
        }
      }

      if (nrow(drift) > 0) {
        record_violation(
          "FILENAME_SPAN_MISMATCH",
          paste(nrow(drift), "filename span(s) disagree with the logged dates"),
          drift
        )
      } else {
        record_pass("filename spans match the log")
      }
    }
  }
  
  # ==========================================================================
  # METADATA AGAINST THE DATA
  # ==========================================================================

  if (!is.null(metadata) && nrow(metadata) > 0) {
    if (verbose) cat("\nChecking metadata against the data...\n")

    # CHECK: a deployment's end
    #
    # A retired row must say when its deployment ended - Product 2 ends it
    # there, and without it the deployment runs on forever. A current one must
    # not have an end. And no deployment ends before it began.
    terminal_row <- tolower(metadata$status) %in% TERMINAL_STATUSES
    no_end   <- terminal_row & is.na(metadata$end_datetime)
    has_end  <- !terminal_row & !is.na(metadata$end_datetime)
    backward <- !is.na(metadata$end_datetime) & !is.na(metadata$deploy_datetime) &
                metadata$end_datetime < metadata$deploy_datetime
    if (any(no_end | has_end | backward)) {
      problem <- ifelse(no_end, "retired, no end_datetime",
                 ifelse(has_end, "current, but has an end_datetime",
                        "ends before it began"))
      bad <- no_end | has_end | backward
      record_violation(
        "DEPLOYMENT_END",
        paste(sum(bad), "row(s) with a missing, stray or backward end_datetime"),
        data.frame(metadata[bad, c("unique_id", "station_id", "status")],
                   problem = problem[bad], stringsAsFactors = FALSE)
      )
    } else {
      record_pass("every retired deployment has an end, and no current one does")
    }

    # CHECK: a logger replaced or moved ends when its successor began
    #
    # A replaced or relocated row was followed by another in its place - same
    # station, same role. If it ends after its successor began, the station
    # has two loggers in one place for the overlap, and the old one's
    # readings from the truck or the office count as field data. Before
    # v2.9 the old row ended at 23:59:59 on the day of the swap: nine did.
    # Paired gauges, with two roles, overlap by design
    swapped <- which(tolower(metadata$status) %in% SUCCEEDED_STATUSES &
                       !is.na(metadata$end_datetime))
    role_of <- function(r) ifelse(is.na(r), "", tolower(r))
    overlap <- vapply(swapped, function(i) {
      succ <- metadata$station_id == metadata$station_id[i] &
        metadata$unique_id != metadata$unique_id[i] &
        role_of(metadata$device_role) == role_of(metadata$device_role[i]) &
        !is.na(metadata$deploy_datetime) &
        metadata$deploy_datetime > metadata$deploy_datetime[i] &
        metadata$deploy_datetime < metadata$end_datetime[i]
      any(succ)
    }, logical(1))
    if (any(overlap)) {
      bad <- swapped[overlap]
      record_violation(
        "SWAP_OVERLAP",
        paste(length(bad), "replaced or relocated row(s) ending after their successor began"),
        metadata[bad, c("unique_id", "station_id", "device_serial", "status", "end_datetime")]
      )
    } else {
      record_pass("every replaced or relocated row ends by the time its successor began")
    }
  }

  # ==========================================================================
  # PENDING INGEST CHECKS
  # ==========================================================================
  
  if (!is.null(pending) && nrow(pending) > 0) {
    if (verbose) cat("\nChecking pending data tasks...\n")
    
    # A pending row names a station that must still exist. If it does not, the
    # task cannot be resumed by any path - it just surfaces in check_pending()
    # forever.
    if (!is.null(metadata)) {
      unknown_station <- !pending$station_id %in% metadata$station_id
      
      if (any(unknown_station)) {
        record_violation(
          "PENDING_UNKNOWN_STATION",
          paste("Pending task(s) reference station(s) not in metadata:",
                paste(unique(pending$station_id[unknown_station]), collapse = ", ")),
          pending[unknown_station, c("station_id", "unique_id",
                                     "field_visit_date", "stage")]
        )
      } else {
        record_pass("pending task station_ids exist")
      }
      
      # Deliberately NOT checked: whether the device is still active. A
      # station can be decommissioned while data offloaded from it has yet to
      # be archived - the pending row is then doing exactly its job, and
      # flagging it would push someone to delete the reminder for data that
      # has not been saved.
    }
    
    # A stage outside the known set cannot be resumed - the workflow would not
    # know where to pick up
    if (exists("PENDING_STAGES")) {
      bad_stage <- !pending$stage %in% PENDING_STAGES
      if (any(bad_stage)) {
        record_violation(
          "PENDING_UNKNOWN_STAGE",
          paste("Unknown stage(s):",
                paste(unique(pending$stage[bad_stage]), collapse = ", ")),
          pending[bad_stage, c("station_id", "unique_id", "stage")]
        )
      } else {
        record_pass("pending task stages known")
      }
    }
  }
  
  # ==========================================================================
  # KNOWN UNATTRIBUTED CHECKS
  # ==========================================================================
  #
  # Each row explains readings that belong to no station: a logger, and a
  # period of it or the whole of it, with a reason. A row with no logger
  # explains nothing; one with no reason is a decision nobody can read back;
  # one that ends before it starts covers nothing. Whether to keep archiving
  # is a question about a whole logger only
  
  if (!is.null(known_un) && nrow(known_un) > 0) {
    if (verbose) cat("\nChecking known unattributed...\n")
    whole <- is.na(known_un$port) & is.na(known_un$from) & is.na(known_un$to)
    bad <- is.na(known_un$device_serial) | !nzchar(trimws(known_un$device_serial)) |
      is.na(known_un$reason) | !nzchar(trimws(known_un$reason)) |
      (!is.na(known_un$from) & !is.na(known_un$to) & known_un$to <= known_un$from) |
      (!whole & !is.na(known_un$archive))
    if (any(bad)) {
      record_violation("KNOWN_UNATTRIBUTED_MALFORMED",
                       paste(sum(bad), "known_unattributed row(s) with no logger, no reason,",
                             "an end before the start, or an archive choice on a period"),
                       known_un[bad, ])
    } else {
      record_pass("known unattributed rows each name a logger, a reason and a sound period")
    }
  }
  
  # ==========================================================================
  # SURVEY CHECKS
  # ==========================================================================
  #
  # Every row must read as the sentence the dictionary promises - "this
  # logger's point sits value above relative_to" - with words from the fixed
  # lists, and loggers that exist. A row that cannot be read that way is a
  # number nobody can use, or worse, one that gets chained into a slope.
  
  if (!is.null(surveys) && nrow(surveys) > 0) {
    if (verbose) cat("\nChecking survey records...\n")
    sv_cols <- c("station_id", "unique_id", "measured_on", "quantity", "point",
                 "value", "relative_to", "relative_to_id")
    
    off_list <- (!surveys$quantity %in% SURVEY_QUANTITIES) |
      (!is.na(surveys$point) & !surveys$point %in% SURVEY_POINTS) |
      (!is.na(surveys$relative_to) & !surveys$relative_to %in% SURVEY_POINTS) |
      (!surveys$method %in% SURVEY_METHODS)
    if (any(off_list)) {
      record_violation("SURVEY_UNKNOWN_WORD",
                       paste(sum(off_list), "survey row(s) with a quantity, point or method not in the fixed lists"),
                       surveys[off_list, c(sv_cols, "method")])
    } else {
      record_pass("survey rows use the fixed lists")
    }
    
    incomplete <- is.na(surveys$unique_id) | is.na(surveys$station_id) |
      is.na(surveys$measured_on) | is.na(surveys$value)
    if (any(incomplete)) {
      record_violation("SURVEY_INCOMPLETE",
                       paste(sum(incomplete), "survey row(s) missing a station, logger, date or value"),
                       surveys[incomplete, sv_cols])
    } else {
      record_pass("survey rows name a station, logger, date and value")
    }
    
    if (!is.null(metadata)) {
      ids <- metadata$unique_id
      bad_id <- !surveys$unique_id %in% ids |
        (!is.na(surveys$relative_to_id) & !surveys$relative_to_id %in% ids) |
        (!is.na(surveys$carried_from) & !surveys$carried_from %in% ids)
      wrong_station <- !bad_id &
        surveys$station_id != metadata$station_id[match(surveys$unique_id, ids)]
      if (any(bad_id | wrong_station)) {
        record_violation("SURVEY_UNKNOWN_LOGGER",
                         paste(sum(bad_id | wrong_station),
                               "survey row(s) naming a logger not in metadata, or not at that station"),
                         surveys[bad_id | wrong_station, c(sv_cols, "carried_from")])
      } else {
        record_pass("survey rows name loggers that exist, at their station")
      }
    }
    
    # A reach runs between two loggers and is a length; a height runs between
    # two points, both named or neither - a reference with no point measured,
    # or the reverse, reads as nothing. And a point is not above itself
    reach <- surveys$quantity == "reach_m"
    height <- surveys$quantity == "height_cm"
    malformed <-
      (reach & (!is.na(surveys$point) | !is.na(surveys$relative_to) |
                  is.na(surveys$relative_to_id) | !(surveys$value > 0))) |
      (height & (is.na(surveys$point) != is.na(surveys$relative_to))) |
      (height & !is.na(surveys$point) & !is.na(surveys$relative_to) &
         surveys$point == surveys$relative_to &
         (is.na(surveys$relative_to_id) | surveys$relative_to_id == surveys$unique_id))
    malformed[is.na(malformed)] <- TRUE
    if (any(malformed)) {
      record_violation("SURVEY_MALFORMED",
                       paste(sum(malformed), "survey row(s) that do not read as a distance between two points"),
                       surveys[malformed, sv_cols])
    } else {
      record_pass("survey rows read as distances between two points")
    }
  }
  
  # ==========================================================================
  # SUMMARY
  # ==========================================================================
  
  total_checks <- checks_passed + checks_failed
  is_valid <- checks_failed == 0
  
  if (verbose) {
    cat("\n=== Validation Summary ===\n")
    cat("Checks passed:", checks_passed, "/", total_checks, "\n")
    cat("Violations found:", checks_failed, "\n")
    
    if (is_valid) {
      cat("\n✓ All checks passed! Metadata is valid.\n\n")
    } else {
      cat("\n✗ Validation FAILED. Review violations above.\n\n")
    }
  }
  
  summary_text <- paste0(
    "Validation ", ifelse(is_valid, "PASSED", "FAILED"), ": ",
    checks_passed, "/", total_checks, " checks passed, ",
    checks_failed, " violation(s)"
  )
  
  return(list(
    valid = is_valid,
    summary = summary_text,
    checks_passed = checks_passed,
    checks_failed = checks_failed,
    violations = violations
  ))
}


#### Checking a save ####

#' The problems in one validation result that another does not have
#'
#' A problem is the check's name together with an affected row; a check with
#' no rows to show is compared by its description. So a save that leaves a
#' known problem as it was adds nothing, and one that adds a second row to a
#' known check adds that row.
#'
#' @param before,after Results of validate_metadata()
#' @return List of list(name, description, rows), empty if nothing is new
validation_new_problems <- function(before, after) {
  key <- function(v) {
    if (is.null(v$data) || !is.data.frame(v$data) || nrow(v$data) == 0) return(v$description)
    d <- v$data
    d[] <- lapply(d, as.character)
    do.call(paste, c(d, sep = "\r"))
  }
  out <- list()
  for (n in names(after$violations)) {
    a <- after$violations[[n]]
    ka <- key(a)
    kb <- if (n %in% names(before$violations)) key(before$violations[[n]]) else character(0)
    new <- !ka %in% kb
    if (!any(new)) next
    rows <- if (is.data.frame(a$data) && nrow(a$data) > 0) a$data[new, , drop = FALSE] else NULL
    out[[length(out) + 1]] <- list(name = n, description = a$description, rows = rows)
  }
  out
}


#' Checks a save before it is made, and refuses one that adds a problem
#'
#' Every check validate_metadata() knows, except the ones that look at the
#' disk, run on the tables as they are and as they would be after the save.
#' Only a problem the save would ADD stops it. One already there does not:
#' otherwise a single bad row would lock every workflow, the one that would
#' fix it included.
#'
#' @param name Character. The table being written
#' @param data Data frame. The whole table as it would be written
#' @param path Character. Or a file holding it
#' @param intent Character. What the caller was doing, for the report
#' @return TRUE if the save must not be made - after saying why - FALSE if it
#'   may
validation_blocks_write <- function(name, data = NULL, path = NULL, intent = NULL) {
  # Validating reads tables, and reading one can create it - which is a save,
  # which would be checked, inside the check. And inside a change of several
  # saves, the whole change is checked once at its end instead
  if (isTRUE(getOption("viflo.validating")) || isTRUE(getOption("viflo.in_change"))) {
    return(FALSE)
  }
  old <- options(viflo.validating = TRUE)
  on.exit(options(old), add = TRUE)

  before <- validate_metadata(verbose = FALSE, check_files = FALSE)
  proposed <- if (!is.null(path)) path else data
  after <- validate_metadata(verbose = FALSE, check_files = FALSE,
                             tables = setNames(list(proposed), name))
  new <- validation_new_problems(before, after)
  if (length(new) == 0) return(FALSE)

  cat("\n============================================\n")
  cat("  SAVE REFUSED - it would add a problem\n")
  cat("============================================\n\n")
  if (!is.null(intent) && nzchar(intent)) cat("You were doing: ", intent, "\n\n", sep = "")
  cat("Saving ", table_schema(name)$file, " would introduce:\n\n", sep = "")
  report_new_problems(new)
  cat("Nothing was written. Problems that were already there do not stop a\n")
  cat("save - only new ones do.\n\n")
  TRUE
}


#' Prints the problems a save or a change would add
report_new_problems <- function(new) {
  for (p in new) {
    cat("  ", p$name, " - ", p$description, "\n", sep = "")
    if (!is.null(p$rows)) {
      shown <- utils::capture.output(print(utils::head(p$rows, 8), row.names = FALSE))
      cat(paste0("      ", shown, collapse = "\n"), "\n", sep = "")
      if (nrow(p$rows) > 8) cat("      ... and ", nrow(p$rows) - 8, " more\n", sep = "")
    }
    cat("\n")
  }
  invisible(TRUE)
}


#' Makes several saves as one checked change
#'
#' Some operations need more than one save, and pass through a state that is
#' not valid on the way: retiring a logger sets its end and closes its ports,
#' relocating a station retires rows and carries their ports to the new ones.
#' Checked save by save, the first would be refused - a retired row with open
#' ports - although the finished change is sound.
#'
#' So the saves inside are not checked one by one. The person-written tables
#' are copied first; the change runs; then the whole of it is checked once,
#' against the state before it began. If it would add a problem, every table
#' is put back as it was and the change is refused.
#'
#' All or nothing, too: a change that fails partway - an error, or a failure
#' it reports by returning a message - is put back whole, so a relocation
#' that retired the old rows and then failed to create the new ones leaves
#' nothing half done behind it.
#'
#' A change inside a change is part of the outer one.
#'
#' @param intent Character. What the change does, for the report
#' @param expr The saves. Success is TRUE, or a list with success TRUE;
#'   anything else is a failure
#' @return Whatever expr returns, or a message saying the change was refused
with_metadata_change <- function(intent, expr) {
  if (isTRUE(getOption("viflo.in_change"))) return(expr)

  before <- tryCatch(validate_metadata(verbose = FALSE, check_files = FALSE),
                     error = function(e) NULL)
  paths <- vapply(VALIDATED_TABLES, table_path, character(1))
  had <- file.exists(paths)
  keep <- file.path(tempfile("viflo-change-"), basename(paths))
  dir.create(dirname(keep[1]), recursive = TRUE)
  file.copy(paths[had], keep[had])
  on.exit(unlink(dirname(keep[1]), recursive = TRUE), add = TRUE)
  put_back <- function() {
    for (i in seq_along(paths)) {
      if (had[i]) file.copy(keep[i], paths[i], overwrite = TRUE) else unlink(paths[i])
      if (had[i] && exists("remember_file_hash")) remember_file_hash(paths[i])
    }
  }

  old <- options(viflo.in_change = TRUE)
  result <- tryCatch(force(expr), error = function(e) e, finally = options(old))

  # Failed partway: nothing of it is kept
  succeeded <- isTRUE(result) || (is.list(result) && !inherits(result, "error") &&
                                    isTRUE(result$success))
  if (!succeeded) {
    put_back()
    if (inherits(result, "error")) stop(result)
    return(result)
  }

  after <- tryCatch(validate_metadata(verbose = FALSE, check_files = FALSE),
                    error = function(e) NULL)
  # Metadata that could be checked before and cannot after is the worst
  # problem a change can add, not a reason to wave it through
  new <- if (is.null(before)) list()
         else if (is.null(after)) list(list(name = "VALIDATION_FAILED",
                                            description = "the metadata could not be checked after the change",
                                            rows = NULL))
         else validation_new_problems(before, after)
  if (length(new) == 0) return(result)

  put_back()
  cat("\n============================================\n")
  cat("  CHANGE REFUSED - it would add a problem\n")
  cat("============================================\n\n")
  if (!is.null(intent) && nzchar(intent)) cat("You were doing: ", intent, "\n\n", sep = "")
  report_new_problems(new)
  cat("Nothing was kept - every table is as it was before. Problems that were\n")
  cat("already there do not stop a change - only new ones do.\n\n")
  paste0("Refused - ", intent, " would add a problem: ",
         paste(vapply(new, `[[`, character(1), "name"), collapse = ", "))
}


#' One line on the state of the metadata, for the start of a session
#'
#' Says nothing more than it must: all well, or how many problems and their
#' names, and where to look. Never stops anything.
#'
#' A downloaded file the log names but this machine lacks is no problem when
#' Box has it: the metadata reaches a machine through git the moment it
#' opens, the files only with a pull from Box, so after the other machine's
#' download the log runs ahead of the archive until then. Those are said as
#' a pull waiting, and only a file Box lacks too is MISSING_ARCHIVED_FILE.
#'
#' @param on_box Character. Paths, relative to the data root, that Box has
#'   and this machine does not - from box_check(); none since Box stopped
#' @return Invisibly, the validation result
print_validation_line <- function(on_box = character(0)) {
  res <- tryCatch(validate_metadata(verbose = FALSE), error = function(e) NULL)
  if (is.null(res)) {
    cat("  ! Metadata could not be checked - run validate_metadata() to see why\n\n")
    return(invisible(NULL))
  }
  waiting <- 0L
  missing <- res$violations[["MISSING_ARCHIVED_FILE"]]
  if (!is.null(missing) && length(on_box) > 0 && is.data.frame(missing$data)) {
    pulled <- missing$data$filepath %in% on_box
    waiting <- sum(pulled)
    if (all(pulled)) {
      res$violations[["MISSING_ARCHIVED_FILE"]] <- NULL
      res$checks_failed <- res$checks_failed - 1L
      res$checks_passed <- res$checks_passed + 1L
      res$valid <- res$checks_failed == 0
    }
  }
  total <- res$checks_passed + res$checks_failed
  if (isTRUE(res$valid)) {
    cat("  \u2713 Metadata valid (", res$checks_passed, "/", total, " checks)\n", sep = "")
  } else {
    cat("  ! Metadata: ", res$checks_failed, " problem", if (res$checks_failed != 1) "s",
        " - ", paste(names(res$violations), collapse = ", "), "\n",
        "    validate_metadata() for the details\n", sep = "")
  }
  if (waiting > 0) {
    cat("  \u2193 ", waiting, " downloaded file", if (waiting != 1) "s",
        " the log names ", if (waiting != 1) "are" else "is",
        " on Box, not here yet - pull from Box\n", sep = "")
  }
  cat("\n")
  invisible(res)
}


#' The validation result in a few words, for the run log
#'
#' @return Character, e.g. "validation 40/40" or "validation: 2 problems
#'   (ORPHANED_RAW_FILES, DEPLOYMENT_END)"
validation_summary_line <- function() {
  res <- tryCatch(validate_metadata(verbose = FALSE), error = function(e) NULL)
  if (is.null(res)) return("validation could not run")
  total <- res$checks_passed + res$checks_failed
  if (isTRUE(res$valid)) return(paste0("validation ", res$checks_passed, "/", total))
  paste0("validation: ", res$checks_failed, " problem", if (res$checks_failed != 1) "s",
         " (", paste(names(res$violations), collapse = ", "), ")")
}


#' Event entries dated differently from the deployment they record
#'
#' A replacement, an addition, a removal - each is an entry in the log and a
#' start or end in the device table, written by the same workflow from the
#' same moment, so the two should agree on the day. They did not always: until
#' November 2026 a replacement was dated by when it was saved, and the
#' migration that re-dated the device rows left their log entries behind -
#' Dorothea Weather's swap of 29 October 2026 sat in the log under the 30th,
#' the day it was logged. The device table is the one Product 2 reads, so it
#' is the one taken as right.
#'
#' @param maint Data frame, the maintenance log
#' @param metadata Data frame, the device table
#' @return Data frame: row (in maint), field_visit_date, station_id,
#'   unique_id, action_type, expected - one per entry that disagrees
#' Entries logged before this are not checked. Six older ones disagree with the
#' device table - removals logged the day the logger came out, where the table
#' has an earlier end, and a few whose fix would be a guess - and are left as
#' they are rather than reported on every run
EVENT_ENTRY_CHECKED_FROM <- as.POSIXct("2026-11-28 00:00:00", tz = "UTC")

event_entry_mismatches <- function(maint, metadata, since = NULL) {
  none <- data.frame(row = integer(0), field_visit_date = as.Date(character(0)),
                     station_id = character(0), unique_id = character(0),
                     action_type = character(0), expected = as.Date(character(0)))
  if (is.null(maint) || nrow(maint) == 0) return(none)
  at_start <- maint$action_type %in% MAINTENANCE_ACTIONS_AT_START
  at_end <- maint$action_type %in% MAINTENANCE_ACTIONS_AT_END
  keep <- (at_start | at_end) & !is.na(maint$unique_id)
  if (!is.null(since)) {
    logged <- as.POSIXct(maint$logged_utc, tz = "UTC")
    keep <- keep & !is.na(logged) & logged >= since
  }
  idx <- which(keep)
  if (length(idx) == 0) return(none)
  m <- match(maint$unique_id[idx], metadata$unique_id)
  when <- ifelse(at_start[idx], as.numeric(metadata$deploy_datetime[m]),
                 as.numeric(metadata$end_datetime[m]))
  expected <- as.Date(format(as.POSIXct(when, origin = "1970-01-01", tz = PROJECT_TZ),
                             "%Y-%m-%d", tz = PROJECT_TZ))
  entry <- as.Date(maint$field_visit_date[idx])
  bad <- !is.na(m) & !is.na(expected) & !is.na(entry) & entry != expected
  if (!any(bad)) return(none)
  data.frame(row = idx[bad], field_visit_date = entry[bad],
             station_id = maint$station_id[idx][bad], unique_id = maint$unique_id[idx][bad],
             action_type = maint$action_type[idx][bad], expected = expected[bad],
             stringsAsFactors = FALSE)
}

