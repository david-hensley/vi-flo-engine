# Shared interactive prompts
#
# Small, reusable question-askers used by every workflow. Kept apart from the
# workflows themselves so that a prompt which already exists is easy to find -
# five near-identical download-approval prompts once existed because it was
# not.
#
# Requires: setup_functions.R, metadata_functions.R
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' @return "Y", "N", or "Q" (if allow_quit=TRUE and user quits)
ui_yes_no <- function(prompt, allow_quit = TRUE) {
  repeat {
    if (allow_quit) {
      cat(prompt, "(Y/N or 'q' to quit): ")
    } else {
      cat(prompt, "(Y/N): ")
    }
    
    response <- toupper(trimws(readline()))
    
    # The spelled-out word and the menu number as well as the letter. Someone
    # answering a question reaches for whichever is natural, and rejecting
    # "yes" on a yes/no question is the kind of pedantry that makes a tool
    # feel hostile.
    if (response %in% c("1", "YES", "YE")) response <- "Y"
    if (response %in% c("2", "NO", "NOPE")) response <- "N"
    
    if (allow_quit && response %in% c("Q", "QUIT")) {
      return("Q")
    }
    
    if (response %in% c("Y", "N")) {
      return(response)
    }
    
    cat("\u26a0\ufe0f  Please enter Y, N, yes, no, 1 or 2",
        if (allow_quit) ", or q to quit" else "", "\n", sep = "")
  }
}

#' Prompt user to select from a numbered menu
#' @param prompt Character. Question to ask
#' @param options Character vector. Menu options
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' @return Selected option string, or NULL if user quit
ui_select_from_menu <- function(prompt, options, allow_quit = TRUE,
                               extra_key = NULL, extra_label = NULL,
                               extra_options = NULL) {

  # An optional extra keystroke that EXTENDS the list rather than choosing from
  # it. Retired stations are the case it was built for: wanted occasionally,
  # and a thirty-nine entry list to reach one of two is a list nobody reads.
  #
  # Pressing the key re-renders with extra_options appended; it is not a
  # selection, so nothing is returned until a number is given.
  showing_extra <- FALSE
  base_options <- options

  # Station lists run to nearly thirty entries and every station at a site
  # shares a prefix, so they read as one undifferentiated block. Grouping them
  # by site makes the list scannable.
  #
  # Detected from the shape of the options rather than switched on by each of
  # the nine callers that build these lists: a station option looks like
  # "sr1_hydro (Salt River 1)". A device option - "21652379 (Adventure)" -
  # starts with digits and has no underscore, so it is left alone.
  # Two shapes are treated as station lists: "sr1_hydro (Salt River 1)" from
  # the workflows, and a bare "sr1_hydro" from the viewers. Both group by
  # watershed; only the first can also separate by site.
  # Worked out per render, not once. The extra key can grow the list, and a
  # lookup computed from the original options would be too short - groups[38]
  # on a 37-entry lookup is NA, and the comparison below fails outright.
  describe <- function(opts) {
    # Two shapes count as a station list: "sr1_hydro (Salt River 1)" from the
    # workflows, and a bare "sr1_hydro" from the viewers. Both group by
    # watershed; only the first can also separate by site.
    #
    # Detected from the shape rather than switched on by each of the nine
    # callers. A device option - "21652379 (Adventure)" - starts with digits
    # and has no underscore, so it is left alone.
    with_site <- all(grepl("^[a-z][a-z0-9]*_[a-z0-9]+ \\(.+\\)$", opts))
    bare_ids  <- all(grepl("^[a-z][a-z0-9]*_[a-z0-9]+$", opts))
    if (!(length(opts) > 3 && (with_site || bare_ids))) {
      return(list(watersheds = NULL, groups = NULL))
    }

    # Looked up rather than derived from the site name, which would mean
    # stripping a trailing number and would break on sites carrying an area -
    # "Bethlehem Adventure 2" belongs to the Bethlehem watershed.
    tryCatch({
      meta <- load_zentra_metadata()
      ids <- sub(" \\(.*$", "", opts)
      field <- function(col) vapply(ids, function(id) {
        v <- meta[[col]][meta$station_id == id]
        if (length(v) == 0 || is.na(v[1])) NA_character_ else as.character(v[1])
      }, character(1), USE.NAMES = FALSE)
      list(watersheds = field("watershed"), groups = field("site_full"))
    }, error = function(e) list(watersheds = NULL, groups = NULL))
  }

  # A station list can also be answered by typing the station: in a list of
  # forty, the number means scrolling to find it, and the id is already known.
  # The whole id, or as much of it as names one station - "dor1_w" - and a
  # retired station behind the extra key is found as well, without showing it
  station_shaped <- function(opts) length(opts) > 0 &&
    all(grepl("^[a-z][a-z0-9]*_[a-z0-9]+( \\(.+\\))?$", opts))
  by_station <- station_shaped(c(base_options, extra_options))

  repeat {
    options <- if (showing_extra) c(base_options, extra_options) else base_options

    described  <- describe(options)
    watersheds <- described$watersheds
    groups     <- described$groups

    cat(prompt, "\n", sep = "")
    for (i in seq_along(options)) {
      new_watershed <- !is.null(watersheds) && !is.na(watersheds[i]) &&
                       (i == 1 || !identical(watersheds[i], watersheds[i - 1]))

      if (new_watershed) {
        if (i > 1) cat("\n")
        cat("  === ", watersheds[i], " ", strrep("=", max(2, 34 - nchar(watersheds[i]))),
            "\n", sep = "")
      } else if (!is.null(groups) && i > 1 &&
                 !identical(groups[i], groups[i - 1])) {
        # identical() rather than != : a station the lookup could not place
        # gives NA, and NA != NA is NA, which is not a condition
        cat("\n")
      }

      cat("  ", i, ". ", options[i], "\n", sep = "")
    }
    
    offer_extra <- !is.null(extra_key) && !is.null(extra_options) &&
                   length(extra_options) > 0 && !showing_extra

    if (offer_extra) {
      cat("\n  ", extra_key, ". ", extra_label, "\n", sep = "")
    }

    what <- if (by_station) "Enter number or station" else "Enter selection"
    if (allow_quit) {
      cat("\n", what, " (or 'q' to quit): ", sep = "")
    } else {
      cat("\n", what, ": ", sep = "")
    }
    
    selection <- trimws(readline())
    
    if (allow_quit && tolower(selection) == "q") {
      return(NULL)
    }

    if (offer_extra && tolower(selection) == tolower(extra_key)) {
      showing_extra <- TRUE
      cat("\n")
      next
    }
    
    if (grepl("^[0-9]+$", selection)) {
      selection_num <- as.numeric(selection)
      if (selection_num >= 1 && selection_num <= length(options)) {
        return(options[selection_num])
      } else {
        cat("⚠️  Invalid number. Please enter 1-", length(options), "\n", sep = "")
      }
    } else if (by_station && nzchar(selection)) {
      every <- unique(c(base_options, extra_options))
      ids <- sub(" \\(.*$", "", every)
      typed <- tolower(selection)
      hit <- which(ids == typed)
      if (length(hit) == 0) hit <- which(startsWith(ids, typed))
      if (length(hit) == 1) return(every[hit])
      if (length(hit) > 1) {
        cat("\u26a0\ufe0f  '", selection, "' could be ", paste(ids[hit], collapse = ", "),
            " - type more of it\n", sep = "")
      } else {
        cat("\u26a0\ufe0f  No station '", selection, "' here - enter a number or a station\n", sep = "")
      }
    } else {
      cat("⚠️  Please enter a number\n")
    }
  }
}

#' Prompt user to select from menu with "other (specify)" option
#' @param prompt Character. Question to ask
#' @param existing_options Character vector. Existing options to show
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' @return Selected/entered value, or NULL if user quit
ui_select_or_specify <- function(prompt, existing_options, allow_quit = TRUE,
                                extra_options = NULL, extra_key = NULL,
                                extra_label = NULL) {

  # A second list the caller can offer behind a key - retired stations behind
  # "r", say - so a long list stays short until somebody asks for the rest.
  #
  # These were once referenced here without being parameters, which made every
  # call to this function fail at the first mention of extra_key: the menu
  # printed, the function died before reading a selection, and whatever the
  # user typed next went to the R console. Ten prompts were affected.
  showing_extra <- FALSE

  repeat {
    options_now <- if (showing_extra) c(existing_options, extra_options)
                   else existing_options
    cat(prompt, "\n", sep = "")
    for (i in seq_along(options_now)) {
      cat("  ", i, ". ", options_now[i], "\n", sep = "")
    }
    cat("  ", length(options_now) + 1, ". other (specify)\n", sep = "")
    
    offer_extra <- !is.null(extra_key) && !is.null(extra_options) &&
                   length(extra_options) > 0 && !showing_extra

    if (offer_extra) {
      cat("\n  ", extra_key, ". ", extra_label, "\n", sep = "")
    }

    if (allow_quit) {
      cat("\nEnter selection (or 'q' to quit): ")
    } else {
      cat("\nEnter selection: ")
    }
    
    selection <- trimws(readline())
    
    if (allow_quit && tolower(selection) == "q") {
      return(NULL)
    }

    if (offer_extra && tolower(selection) == tolower(extra_key)) {
      showing_extra <- TRUE
      cat("\n")
      next
    }
    
    if (grepl("^[0-9]+$", selection)) {
      selection_num <- as.numeric(selection)
      
      if (selection_num >= 1 && selection_num <= length(options_now)) {
        return(options_now[selection_num])
      } else if (selection_num == length(options_now) + 1) {
        # Other - specify custom value
        cat("Enter value: ")
        custom_value <- trimws(readline())
        if (custom_value != "") {
          return(custom_value)
        } else {
          cat("⚠️  Value cannot be empty\n")
        }
      } else {
        cat("⚠️  Invalid number\n")
      }
    } else {
      cat("⚠️  Please enter a number\n")
    }
  }
}

#' Prompt user for a date
#' @param prompt Character. Question to ask
#' @param allow_today Logical. Allow pressing Enter for today (default TRUE)
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' @return Date string (YYYY-MM-DD) or NULL if quit
ui_prompt_date <- function(prompt, allow_today = TRUE, allow_quit = TRUE) {
  repeat {
    if (allow_today) {
      cat(prompt, " (YYYY-MM-DD)\n")
      cat("Or press Enter for today: ")
    } else {
      cat(prompt, " (YYYY-MM-DD): ")
    }
    
    date_input <- trimws(readline())
    
    if (allow_quit && tolower(date_input) == "q") {
      return(NULL)
    }
    
    if (allow_today && date_input == "") {
      return(as.character(Sys.Date()))
    }
    
    # Try to parse date
    parsed_date <- tryCatch({
      as.Date(date_input)
    }, error = function(e) {
      NULL
    })
    
    if (!is.null(parsed_date)) {
      return(as.character(parsed_date))
    }
    
    cat("⚠️  Invalid date format. Please use YYYY-MM-DD\n")
  }
}

#' Prompt user for a datetime
#' @param prompt Character. Question to ask
#' @param allow_now Logical. Allow pressing Enter for now (default TRUE)
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' @param timezone Character. Timezone to use (default "America/Puerto_Rico")
#' @return POSIXct datetime or NULL if quit
ui_prompt_datetime <- function(prompt, allow_now = TRUE, allow_quit = TRUE, 
                               timezone = PROJECT_TZ) {
  repeat {
    if (allow_now) {
      cat(prompt, " (YYYY-MM-DD HH:MM:SS)\n")
      cat("Or press Enter for now: ")
    } else {
      cat(prompt, " (YYYY-MM-DD HH:MM:SS): ")
    }
    
    datetime_input <- trimws(readline())
    
    if (allow_quit && tolower(datetime_input) == "q") {
      return(NULL)
    }
    
    if (allow_now && datetime_input == "") {
      return(as.POSIXct(Sys.time(), tz = timezone))
    }
    
    # With or without seconds - a field time is rarely known to the second
    parsed_datetime <- tryCatch({
      fmt <- if (grepl("^\\s*[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{1,2}:[0-9]{2}\\s*$", datetime_input))
        "%Y-%m-%d %H:%M" else "%Y-%m-%d %H:%M:%S"
      as.POSIXct(datetime_input, format = fmt, tz = timezone)
    }, error = function(e) {
      NULL
    })
    
    if (!is.null(parsed_datetime) && !is.na(parsed_datetime)) {
      return(parsed_datetime)
    }
    
    cat("⚠️  Invalid datetime format. Please use YYYY-MM-DD HH:MM, seconds optional\n")
  }
}

#' Display status reference and prompt for status change
#' @param current_status Character. Current status value
#' @param allow_quit Logical. Allow 'q' to quit (default TRUE)
#' The working statuses only - ending a deployment is a workflow of its own
#' @return New status string, or NULL if user quit, or current_status if no change
ui_prompt_status_change <- function(current_status, allow_quit = TRUE) {
  cat("\nCurrent status: ", current_status, "\n", sep = "")
  cat("\nStatus options:\n")
  for (st in ACTIVE_STATUSES) cat("  ", format(st, width = 16), " = ", STATUS_MEANINGS[[st]], "\n", sep = "")
  cat("\n  Note: For replacement/relocation/decommissioning, use those workflows\n")
  
  cat("\n")
  
  # Phrased so that Y means "nothing happened", matching the rest of the
  # manager - where yes is the answer when things are as expected.
  keep_response <- ui_yes_no("Keep same status?", allow_quit = allow_quit)
  
  if (is.null(keep_response) || keep_response == "Q") {
    return(NULL)
  }
  
  if (keep_response == "Y") {
    return(current_status)
  }
  
  # From the list only: a status typed in would be one nothing knows
  new_status <- ui_select_from_menu("Select new status:", ACTIVE_STATUSES)
  
  return(new_status)
}

################################################################################
#### CONSOLE UI MAIN FUNCTIONS ####
################################################################################
# These are the main interactive functions that users call
# Each handles a specific workflow

#' Prompts for a device status, in a deliberate order, with meanings
#'
#' The generic picker sorted whatever statuses happened to exist in the
#' metadata alphabetically, which put "defunct" first and offered no clue what
#' any of them meant. Statuses are a fixed vocabulary, so they are listed here
#' explicitly rather than discovered - a new status should be a considered
#' addition, not something that appears because someone typed it once.
#'
#' Terminal statuses (replaced, relocated, decommissioned) are deliberately
#' absent: those are set by their own workflows, which log the event.
#'
#' @param allow_quit Logical. Allow 'q' to cancel
#' @param extra_key Character. A key that extends the list rather than
#'   selecting from it - "r" to show retired stations, say
#' @param extra_label Character. What that key does, shown beneath the list
#' @param extra_options Character vector. Appended when the key is pressed (default TRUE)
#' @return Status string, or NULL if canceled
ui_prompt_device_status <- function(allow_quit = TRUE) {

  statuses <- ACTIVE_STATUSES
  meanings <- STATUS_MEANINGS

  repeat {
    cat("\nSelect device status:\n")
    for (i in seq_along(statuses)) {
      cat("  ", i, ". ", format(statuses[i], width = 14), " ",
          meanings[statuses[i]], "\n", sep = "")
    }
    cat("  ", length(statuses) + 1, ". other (specify)\n", sep = "")

    if (allow_quit) {
      cat("\nEnter selection (or 'q' to quit): ")
    } else {
      cat("\nEnter selection: ")
    }

    choice <- trimws(readline())

    if (allow_quit && tolower(choice) == "q") return(NULL)

    if (grepl("^[0-9]+$", choice)) {
      n <- as.numeric(choice)

      if (n >= 1 && n <= length(statuses)) return(statuses[n])

      if (n == length(statuses) + 1) {
        cat("Enter status: ")
        custom <- tolower(trimws(readline()))
        if (custom == "") {
          cat("⚠️  Status cannot be empty\n")
          next
        }
        # A status outside the vocabulary will fail validate_metadata(), so
        # say that now rather than letting it surface later.
        cat("\n⚠️  '", custom, "' is not one of the known statuses. It will be\n",
            "   reported as a violation by validate_metadata() until it is\n",
            "   added to the valid list in validation_functions.R.\n", sep = "")
        if (ui_yes_no("Use it anyway?", allow_quit = FALSE) == "Y") return(custom)
        next
      }
    }

    cat("⚠️  Invalid selection\n")
  }
}

#' Asks whether a station may be downloaded automatically
#'
#' metadata_approved is a safety interlock for the automated download job: it
#' sits FALSE, a human sets it TRUE to say "the metadata for this station is
#' current", and the job resets it after running.
#'
#' It means ONE thing - that the record is up to date. It does NOT mean "there
#' is new data worth fetching". Those coincide for a cell-connected station and
#' come apart for a local one, whose metadata can be perfectly current while
#' the cloud has nothing new because the upload is still on someone's phone.
#' Conflating them makes the question unanswerable.
#'
#' A redundant download is not harmful - it costs a duplicate file, which
#' check_raw_overlap() reports - so data availability is not worth gating on.
#'
#' Shared by every workflow that asks, because the same rule living in several
#' places is how one of them ends up out of date.
#'
#' @param station_id Character
#' @param apply Logical. Write the answer immediately (default TRUE). Pass
#'   FALSE where the row being approved does not exist yet - relocation
#'   collects values for a row it creates later, and writing here would set
#'   the flag on the row about to go terminal, before the user has even
#'   confirmed the move
#' @return TRUE if approved, FALSE otherwise
ui_prompt_metadata_approval <- function(station_id, apply = TRUE) {

  # Manual stations are NOT skipped. The old flag gated automatic downloads,
  # which a manual device cannot have - but this one asserts that the record is
  # complete enough to attribute data to, and a HOBO's readings get attributed
  # like any other.

  # Named, because two stations on one logger produce two of these in a row
  # and nothing else distinguishes them.
  cat("\n--- METADATA REVIEW: ", station_id, " ---\n\n", sep = "")
  cat("Has anything changed in the field that is not yet logged?\n")
  cat("A device swapped, a station moved, a sensor on a different port.\n")
  cat("(A broken logger or sensor, correctly recorded as broken, is fine.)\n")

  response <- ui_yes_no("\nDoes the record match reality?", allow_quit = FALSE)

  if (response != "Y") {
    cat("\u2713 Noted as incomplete - confirm it once the record is up to date\n")
    # A "no" is still a review: someone looked and answered. Recording when
    # matters as much as recording what.
    if (apply) update_metadata_approval(station_id, FALSE)
    return(invisible(FALSE))
  }

  if (!apply) return(invisible(TRUE))

  result <- update_metadata_approval(station_id, TRUE)
  if (!isTRUE(result)) {
    cat("\u26a0\ufe0f  Warning: could not record the review: ", result, "\n",
        sep = "")
    return(invisible(FALSE))
  }

  cat("\u2713 Record confirmed complete\n")

  #### Other stations on the same logger ####
  #
  # One ZL6 can serve a weather station and a vwc station, and whoever is
  # answering has just looked at the box that serves both. Without this, a
  # visit logged under one of them leaves the other reading "never reviewed"
  # months later - which is exactly what happened to uvi_weather, dated March
  # while the September work on its own logger went under uvi_vwc1.
  #
  # Offered rather than applied: the record being correct for one station does
  # not make it correct for the other. Depths and roles differ.
  companions <- tryCatch({
    meta <- load_zentra_metadata()
    terminal <- TERMINAL_STATUSES

    sn <- meta$device_serial[meta$station_id == station_id &
                             !tolower(meta$status) %in% terminal]
    sn <- unique(sn[!is.na(sn)])
    if (length(sn) == 0) character(0) else {
      others <- meta$station_id[meta$device_serial %in% sn &
                                !tolower(meta$status) %in% terminal &
                                meta$station_id != station_id]
      unique(others[!is.na(others)])
    }
  }, error = function(e) character(0))

  for (cs in companions) {
    cat("\n", cs, " is on the same logger.\n", sep = "")
    if (ui_yes_no(paste0("Does its record match reality too?"),
                  allow_quit = FALSE) == "Y") {
      update_metadata_approval(cs, TRUE)
      cat("\u2713 ", cs, " confirmed\n", sep = "")
    } else {
      update_metadata_approval(cs, FALSE)
      cat("\u2713 ", cs, " noted as incomplete\n", sep = "")
    }
  }

  invisible(TRUE)
}


################################################################################


#' Establishes an elevation for a new device
#'
#' Tries USGS 3DEP first, since it is authoritative for US territories and
#' returns 1 m lidar where available. Where that cannot answer - outside US
#' coverage, or no connection - the URL is shown so the value can be looked up
#' by hand, and a typed value is always accepted.
#'
#' Every row gets one, whatever its role: `elev` is the ground at the
#' coordinates. The difference between a paired gauge's loggers is never taken
#' from it - that is measured in the field and kept in surveys.csv.
#'
#' @param lat Numeric latitude
#' @param lon Numeric longitude
#' @param station_type Character, e.g. "hydro"
#' @param device_role Character or NA
#' @return List with elev (numeric or NA) and elev_source (character or NA)
ui_prompt_elevation <- function(lat, lon, station_type = NA, device_role = NA) {

  none <- list(elev = NA_real_, elev_source = NA_character_)

  cat("\n--- ELEVATION ---\n\n")

  if (!exists("lookup_elevation")) {
    suppressMessages(try(load_functions("elevation"), silent = TRUE))
  }

  #### Try the lookup ####
  res <- NULL
  if (exists("lookup_elevation")) {
    repeat {
      cat("Looking up...\n")
      res <- lookup_elevation(lat, lon)
      # USGS could not be reached, and the coarse global model answered: kept
      # if wanted, but USGS is worth another try - it covers every VI-FLO site
      if (!isTRUE(res$ok) || !identical(res$fallback, "usgs_unreachable")) break
      cat("  ! USGS could not be reached - this is the coarse global model (about 90 m)\n")
      if (ui_yes_no("  Try USGS again?", allow_quit = FALSE) == "N") {
        cat("  (Kept as the global value. 'Correct device details' can look it up\n")
        cat("   again later, and the to-do list will remind you.)\n")
        break
      }
    }
  }

  if (!is.null(res) && isTRUE(res$ok)) {
    label <- elevation_source_label(res)
    cat("  \u2713 ", res$elev, " m", sep = "")
    if (!is.na(res$resolution)) {
      cat("   [USGS 3DEP, ", res$resolution, " m DEM]", sep = "")
    } else {
      cat("   [", label, "]", sep = "")
    }
    cat("\n\n")

    if (ui_yes_no("Accept this elevation?", allow_quit = FALSE) == "Y") {
      return(list(elev = res$elev, elev_source = label))
    }
    cat("\nEnter a different value instead.\n")

  } else {
    if (!is.null(res)) cat("  \u2717 ", res$message, "\n", sep = "")
    cat("\nLook it up here and paste the value:\n\n")
    cat("     ", build_elevation_url(lat, lon), "\n\n", sep = "")
    cat("For a location outside US coverage, use any DEM source - but use the\n")
    cat("SAME one for every station, or the elevations stop being comparable.\n")
  }

  #### Manual entry ####
  repeat {
    cat("\nElevation in meters (or press Enter to leave blank): ")
    input <- trimws(readline())

    if (input == "") {
      cat("\u2713 No elevation recorded - it can be added later with\n")
      cat("  'Correct device details' (option 9)\n")
      return(none)
    }

    value <- suppressWarnings(as.numeric(input))
    if (is.na(value)) {
      cat("\u26a0\ufe0f  Not a number.\n")
      next
    }
    if (value < -5 || value > 600) {
      cat("\u26a0\ufe0f  ", value, " m is outside the plausible range for this region.\n",
          sep = "")
      if (ui_yes_no("  Use it anyway?", allow_quit = FALSE) == "N") next
    }

    #### Where did it come from? ####
    cat("\nWhere does this value come from?\n")
    cat("  1. A DEM lookup site\n")
    cat("  2. A GNSS receiver in the field\n")
    cat("  3. Other / not sure\n")
    cat("Selection: ")
    choice <- trimws(readline())

    src <- switch(choice,
                  "1" = "dem_manual",
                  "2" = "gnss",
                  NA_character_)

    cat("\u2713 Elevation: ", value, " m",
        if (!is.na(src)) paste0(" (", src, ")") else "", "\n", sep = "")
    return(list(elev = value, elev_source = src))
  }
}


#' Prompts for a new device's sensor height
#'
#' Asked when a device goes in, and recorded in surveys.csv against its new
#' deployment - the measuring point's height above the ground for a weather
#' station, above the streambed or pond bed for anything else. Remeasured
#' later with the survey workflow, where any point can be measured against
#' any other.
#'
#' Asked differently by station type:
#'   - vwc: not asked. A soil moisture logger carries several sensors at
#'     several depths, recorded per port as `depth_cm` in zentra_ports.csv
#'   - weather: 200 cm offered, the standard mounting height - recorded as
#'     `nominal` if taken, since nobody measured it
#'   - anything else, chiefly hydro and pond: blank when not yet measured,
#'     which is the honest state for most stream gauges
#'
#' @param station_type Character
#' @return Numeric cm, or NA. Carries attribute "method": "nominal" for the
#'   standard weather height taken as offered, "tape" for a typed value
ui_prompt_sensor_height <- function(station_type) {

  type <- tolower(trimws(as.character(station_type)))
  with_method <- function(v, m) { attr(v, "method") <- m; v }

  if (!is.na(type) && type == "vwc") {
    cat("\n\u2713 Sensor height: not applicable - soil sensor depths are recorded per port\n")
    return(NA_real_)
  }

  cat("\n--- SENSOR HEIGHT ---\n\n")
  weather <- !is.na(type) && type == "weather"
  if (weather) {
    cat("Height of the sensors above the ground, in centimeters.\n")
    cat("Enter for the standard 200 cm, 'none' to leave blank, or a measured value: ")
  } else {
    cat("Height of the logger's measuring point above the streambed (or pond\n")
    cat("bed), in centimeters. Enter if not yet measured, or a value: ")
  }

  repeat {
    input <- trimws(readline())
    if (input == "" && weather) {
      cat("\u2713 Sensor height: 200 cm, the standard\n")
      return(with_method(200, "nominal"))
    }
    if (input == "" || tolower(input) == "none") {
      cat("\u2713 Sensor height not recorded\n")
      return(NA_real_)
    }
    value <- suppressWarnings(as.numeric(input))
    if (is.na(value)) {
      cat("\u26a0\ufe0f  Not a number. Enter centimeters, e.g. 28: ")
      next
    }
    # Below the bed is possible - a sensor dug in - but unusual enough to
    # confirm, as is anything above 5 m
    if (value < 0 || value > 500) {
      cat("\u26a0\ufe0f  ", value, " cm is unusual - ", if (value < 0) "below the bed or ground" else "over 5 m up",
          ".\n", sep = "")
      if (ui_yes_no("Is that right?", allow_quit = FALSE) == "N") {
        cat("Enter centimeters: ")
        next
      }
    }
    cat("\u2713 Sensor height: ", value, " cm\n", sep = "")
    return(with_method(value, "tape"))
  }
}


#' Asks for a device's name, offering ZentraCloud's
#'
#' A ZL6 is already named on ZentraCloud, and typing it again is a chance to
#' type it differently. When the serial is on the account with a name, Enter
#' takes that name; otherwise Enter leaves the device unnamed. One question
#' either way.
#'
#' @param device_serial Character
#' @param devices ZentraCloud device list; fetched for a ZL6 serial if NULL
#' @return Character name, or NA
ui_ask_device_name <- function(device_serial, devices = NULL, known = NA) {
  cloud <- NA_character_
  if (grepl("^z6-", device_serial)) {
    if (is.null(devices)) {
      devices <- tryCatch(zc_call("zc_list_devices"), error = function(e) NULL)
    }
    if (!is.null(devices)) {
      n <- device_display_name(device_serial, meta = data.frame(device_serial = character(0)),
                               devices = devices)
      if (!identical(n, device_serial)) cloud <- n
    }
  }
  # A logger back in service keeps the name it had, unless the cloud says
  # otherwise
  if (is.na(cloud) && length(known) == 1 && !is.na(known) && nzchar(trimws(known))) {
    cloud <- trimws(known)
    cat("\nThis logger was last named '", cloud, "'.\n", sep = "")
    cat("Press Enter to keep that name, or type another:\n")
  } else if (!is.na(cloud)) {
    cat("\nZentraCloud calls this logger '", cloud, "'.\n", sep = "")
    cat("Press Enter to use that name, or type another:\n")
  } else {
    cat("\nEnter device name (optional, press Enter to skip) - this is how\n")
    cat("the device was named in its own software:\n")
  }
  name <- trimws(readline())
  if (!nzchar(name)) name <- cloud
  if (is.na(name)) cat("\u2713 No device name\n") else cat("\u2713 Device name: ", name, "\n", sep = "")
  name
}

