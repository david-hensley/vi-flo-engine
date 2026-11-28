################################################################################
#                        LOCAL DATA INGEST FUNCTIONS                           #
#                                                                              #
# Brings manually-offloaded data into the archive: data pulled off a HOBO       #
# logger by shuttle, or off a local Zentra by hand, rather than through the    #
# ZentraCloud API.                                                             #
#                                                                              #
# The workflow is deliberately transactional at the end rather than the        #
# start. maintenance_log, last_visit and last_download_date record what        #
# happened in the FIELD and are written immediately - they stay true whether   #
# or not the file ever reaches the archive. download_log and last_record_date  #
# assert something about the ARCHIVE, and are written only once the data is    #
# genuinely in it.                                                             #
#                                                                              #
# If the user cannot finish, nothing is abandoned - a pending_ingest row       #
# records the stage reached and check_pending() raises it every time the       #
# metadata manager opens. The system remembers, not the person.                #
#                                                                              #
# Requires: setup_functions.R, metadata_functions.R, file_naming_functions.R,  #
#           pending_ingest_functions.R, metadata_manager_functions.R           #
################################################################################

################################################################################
#                                                                              #
#   >>>>>  USER-FACING INSTRUCTION TEXT - EDIT THE BLOCKS BELOW  <<<<<         #
#                                                                              #
#   Everything between the ===== EDIT ===== banners is text shown to the       #
#   person doing the work. Rewrite freely. Anything in {curly braces} is       #
#   substituted at runtime - keep those tokens intact.                         #
#                                                                              #
#   Available tokens:                                                          #
#     {shuttle_dir}   absolute path to the shuttle readout folder              #
#     {raw_dir}       absolute path to the Product 1 folder for this device    #
#     {temp_file}     the filename to save the export as - the logger's name   #
#     {station_id}    station being worked on, e.g. sr1_hydro                  #
#                                                                              #
################################################################################

##### ===== EDIT: HOBO EXPORT INSTRUCTIONS ===== #####
HOBO_EXPORT_INSTRUCTIONS <- "
To proceed, you must export raw .hobo files from the shuttle to CSV.
Follow these steps:

1. Navigate to the raw shuttle folder here:

     {shuttle_dir}

2. Find the .hobo file for THIS logger:

     >>>  {device_file}  <<<

   Several loggers may be in the same readout folder, and their names are
   not always obvious. Take a moment to check you have the right one.

3. Double click that file to open it in HOBOware
4. A pop-up called 'Plot Setup' appears. Find the section called
   'Select internal logger events to plot' - UNCHECK every event listed
   there. Change nothing else.
5. When this is done, press 'Plot'
6. You will see a plot of the data on the screen. Now we export it:
   File > Export Table Data
7. A pop-up window appears, change nothing and press 'Export'
8. Navigate to:

     {raw_dir}

   and save it as:

     {temp_file}

   HOBOware offers this name already - just press 'Save'.
"
##### ===== END EDIT ===== #####


##### ===== EDIT: LOCAL ZENTRA EXPORT INSTRUCTIONS ===== #####
# PLACEHOLDER - written generically until a real local Zentra file is in hand.
ZENTRA_LOCAL_EXPORT_INSTRUCTIONS <- "
To proceed, you must transfer the data file off the device and save it as CSV.
Follow these steps:

1. Connect the download cable to the logger and transfer the data file to
   this computer
2. If the file is not already a CSV, open it and save or export it as CSV
3. Save the file here:

     {raw_dir}

   and name it:

     {temp_file}

   then press 'Save'
"
##### ===== END EDIT ===== #####


##### ===== EDIT: OFFLOAD GATE PROMPTS ===== #####
HOBO_OFFLOAD_GATE <- "
Before this download can be archived, the shuttle readout must be offloaded
from the shuttle onto this computer.

Has the data been offloaded from the shuttle to this computer?"

ZENTRA_OFFLOAD_GATE <- "
Before this download can be archived, the data must be off the logger and
onto this computer.

Has the data been transferred from the logger to this computer?"
##### ===== END EDIT ===== #####


##### ===== EDIT: OFFLOAD NOT DONE - WHERE IT GOES ===== #####
HOBO_OFFLOAD_DIRECTIONS <- "
Offload the shuttle readout to this computer, placing the readout folder
here:

     {shuttle_dir}

Then run this download again to continue.
"

ZENTRA_OFFLOAD_DIRECTIONS <- "
Connect the download cable and transfer the data file to this computer,
saving it here:

     {raw_dir}

Then run this download again to continue.
"
##### ===== END EDIT ===== #####


#' Substitutes {tokens} in an instruction block
#' @param template Character. Text containing {tokens}
#' @param ... Named values to substitute
#' @return Character. Text with tokens replaced
fill_instructions <- function(template, ...) {
  values <- list(...)
  out <- template
  for (nm in names(values)) {
    out <- gsub(paste0("\\{", nm, "\\}"), values[[nm]], out, fixed = FALSE)
  }
  out
}


#' Resolves the Product 1 directory for a device
#'
#' Product 1 is keyed by DEVICE, not by station. A station name in a filename
#' is an attribution, and attributions can be wrong - a logger swapped between
#' stations and logged late leaves files filed under the wrong one, correctable
#' only by rebuilding from something the mistake could not reach. The serial is
#' the one identifier that never needs correcting.
#'
#' Station attribution happens at Product 2, in internal/raw/<type>/.
#'
#' @param mfger Character. Manufacturer, to pick the instrument folder
#' @return Character. Absolute path
get_raw_dir <- function(mfger) {
  if (is_hobo_device(mfger)) wds("device_hobo") else wds("device_zentra")
}


#' Resolves the shuttle readout folder
#'
#' Product 0 for HOBO loggers - the .hobo files exactly as they came off the
#' shuttle, kept permanently alongside the Product 1 files derived from them.
#'
#' @return Character. Absolute path
get_shuttle_dir <- function() {
  wds("shuttle_readouts")
}


#' The name an export is saved under
#'
#' The logger's name, as HOBOware offers it for "<name>.hobo" - so the export
#' saves without typing. A logger with no recorded name falls back to its
#' serial.
#'
#' @param device_name Character, or NA
#' @param device_serial Character
#' @return Character filename
export_file_name <- function(device_name, device_serial) {
  if (is.na(device_name) || !nzchar(trimws(device_name))) paste0(device_serial, ".csv")
  else paste0(trimws(device_name), ".csv")
}


#' Finds the export a person has just saved
#'
#' In order: the name asked for; the same name with a stray space or capital
#' - "Windsor Pond level .csv" is the same file to anyone looking at it; an
#' export left under the old "<serial>_raw_temp.csv" name, from a task begun
#' before the change; and failing all three, the newest CSV saved in the
#' folder since the instructions were shown - which the caller offers rather
#' than takes. Whichever is found, the reader still checks the serial inside.
#'
#' @param dir Character. The folder it was saved in
#' @param name Character. The name asked for
#' @param device_serial Character
#' @param since POSIXct. When the instructions were shown
#' @return List: path (NA if nothing), how ("name", "near", "old name",
#'   "newest")
find_export <- function(dir, name, device_serial, since) {
  csvs <- list.files(dir, pattern = "\\.csv$", ignore.case = TRUE)
  if (file.exists(file.path(dir, name))) return(list(path = file.path(dir, name), how = "name"))
  squash <- function(x) tolower(gsub("\\s+", "", x))
  near <- csvs[squash(csvs) == squash(name)]
  if (length(near) == 1) return(list(path = file.path(dir, near), how = "near"))
  old <- paste0(device_serial, "_raw_temp.csv")
  if (old %in% csvs) return(list(path = file.path(dir, old), how = "old name"))
  if (length(csvs) > 0) {
    t <- file.mtime(file.path(dir, csvs))
    fresh <- which(!is.na(t) & t > since)
    if (length(fresh) > 0) {
      newest <- csvs[fresh][which.max(t[fresh])]
      return(list(path = file.path(dir, newest), how = "newest"))
    }
  }
  list(path = NA_character_, how = NA_character_)
}


#' Finds the most recently modified file in the data root
#'
#' Used only when an expected export cannot be found, to help the user locate
#' whatever they actually saved.
#'
#' The `since` anchor is what makes this trustworthy. It is set when the export
#' instructions are displayed, and the workflow then blocks on user input, so
#' nothing machine-generated can land in the data root during the wait.
#' Anything newer than the anchor is therefore the user's doing. Without it,
#' the newest file would often be pending_ingest.csv or a metadata backup -
#' and pointing a user at those under a "you may want to delete this" heading
#' would be actively dangerous.
#'
#' @param since POSIXct. Only consider files modified after this moment
#' @param exclude Character vector. Filenames never reported as candidates
#' @return Data frame with path and mtime, zero rows if nothing qualifies
find_recent_file_in_data_root <- function(since,
                                          exclude = TABLE_SCHEMA$pending_ingest$file) {

  data_root <- Sys.getenv("VI_FLO_DATA_ROOT")
  if (!nzchar(data_root) || !dir.exists(data_root)) {
    return(data.frame(path = character(0), mtime = character(0),
                      stringsAsFactors = FALSE))
  }

  all_files <- list.files(data_root, recursive = TRUE, full.names = TRUE,
                          all.files = FALSE, no.. = TRUE)

  if (length(all_files) == 0) {
    return(data.frame(path = character(0), mtime = character(0),
                      stringsAsFactors = FALSE))
  }

  # Files the workflow itself writes are never candidates
  keep <- !(basename(all_files) %in% exclude)
  # Metadata backups are machine-generated by definition
  keep <- keep & !grepl("[/\\\\]backups[/\\\\]", all_files)
  all_files <- all_files[keep]

  if (length(all_files) == 0) {
    return(data.frame(path = character(0), mtime = character(0),
                      stringsAsFactors = FALSE))
  }

  info <- file.info(all_files)
  recent <- info$mtime > since & !is.na(info$mtime)

  if (!any(recent)) {
    return(data.frame(path = character(0), mtime = character(0),
                      stringsAsFactors = FALSE))
  }

  hits <- all_files[recent]
  times <- info$mtime[recent]
  ord <- order(times, decreasing = TRUE)

  data.frame(
    path = hits[ord],
    mtime = format(times[ord], "%Y-%m-%d %H:%M:%S"),
    stringsAsFactors = FALSE
  )
}


#' Reads an exported CSV and extracts its date range
#'
#' Column names are DETECTED, not assumed. Onset changed its export format
#' when it moved to the LI-COR platform - column names differ and the serial
#' number may be absent - and any file may have been opened in Excel on the
#' way here, which rewrites datetimes into the local format.
#'
#' @param filepath Character. Path to the CSV
#' @param tz Character. Timezone for parsing, or NULL for the one the export
#'   declares in its date column's name - the project's if it declares none
#' @return List with data, start, end, n_records - or NULL with a message on
#'   failure
read_exported_csv <- function(filepath, tz = NULL, expected_serial = NULL) {

  #### Find the header row ####
  # HOBOware writes a title line above the headers - "Plot Title: Backup" -
  # which has one field where the rest of the file has several, and read.csv
  # refuses the file outright. Rather than hardcoding skip = 1, find the first
  # line whose field count matches the body of the file. That survives a
  # format change that adds or removes preamble lines.
  #
  # fileEncoding handles the UTF-8 BOM HOBOware also writes, which would
  # otherwise corrupt the first column name.
  counts <- suppressWarnings(
    tryCatch(count.fields(filepath, sep = ",", quote = "\"",
                          blank.lines.skip = FALSE),
             error = function(e) NULL)
  )

  if (is.null(counts) || length(counts) < 2) {
    cat("\n  X Could not read the file - it may be empty or not a CSV.\n")
    return(NULL)
  }

  look <- counts[seq_len(min(30, length(counts)))]
  body_width <- as.numeric(names(sort(table(look[look > 1]), decreasing = TRUE))[1])
  header_line <- which(look == body_width)[1]

  if (is.na(header_line)) {
    cat("\n  X Could not identify a header row in this file.\n")
    return(NULL)
  }

  skip_lines <- header_line - 1

  if (skip_lines > 0) {
    cat("\n  Skipped ", skip_lines, " preamble line(s) above the header\n", sep = "")
  }

  data <- tryCatch(
    read.csv(filepath, stringsAsFactors = FALSE, check.names = FALSE,
             skip = skip_lines, fileEncoding = "UTF-8-BOM"),
    error = function(e) {
      tryCatch(read.csv(filepath, stringsAsFactors = FALSE, check.names = FALSE,
                        skip = skip_lines),
               error = function(e2) NULL)
    }
  )

  if (is.null(data) || nrow(data) == 0) {
    cat("\n  X Could not read the file, or it contains no rows.\n")
    return(NULL)
  }

  #### Is this the right logger? ####
  # HOBOware embeds the logger serial in the column headers:
  #   "Abs Pres, kPa (LGR S/N: 21352826, SEN S/N: 21352826)"
  # That is a direct check on whether the correct .hobo file was opened -
  # far better than inferring it from dates, which a user has to judge.
  found_serials <- unique(unlist(
    regmatches(names(data),
               gregexpr("(?<=LGR S/N: )[A-Za-z0-9-]+", names(data), perl = TRUE))
  ))

  if (!is.null(expected_serial) && length(found_serials) > 0) {
    if (!expected_serial %in% found_serials) {
      cat("\n  !  WARNING: this file was produced by a different logger.\n\n")
      cat("     Expected serial: ", expected_serial, "\n", sep = "")
      cat("     File says:       ", paste(found_serials, collapse = ", "), "\n\n", sep = "")
      cat("     The wrong .hobo file was almost certainly opened in HOBOware.\n")
      return(NULL)
    } else {
      cat("  Serial matches: ", expected_serial, "\n", sep = "")
    }
  }

  #### Find the datetime column ####
  # Detected, not assumed. Onset changed its export format when it moved to
  # the LI-COR platform, and any file may have been opened in Excel on the way
  # here, which rewrites datetimes into the local format.
  datetime_col <- NULL
  name_patterns <- c("date.*time", "^date$", "^time$", "timestamp")

  for (pattern in name_patterns) {
    hits <- grep(pattern, names(data), ignore.case = TRUE)
    if (length(hits) > 0) {
      datetime_col <- hits[1]
      break
    }
  }

  if (is.null(datetime_col)) {
    # No recognizable name - try parsing each column and take the first that
    # yields dates for most rows.
    for (i in seq_along(data)) {
      attempt <- suppressWarnings(
        tryCatch(coerce_datetime_flexible(data[[i]][1:min(20, nrow(data))], tz),
                 error = function(e) NULL)
      )
      if (!is.null(attempt) && sum(!is.na(attempt)) > 15) {
        datetime_col <- i
        break
      }
    }
  }

  if (is.null(datetime_col)) {
    cat("\n  X Could not identify a date/time column in this file.\n")
    cat("    Columns found: ", paste(names(data), collapse = ", "), "\n", sep = "")
    return(NULL)
  }

  #### Parse it, in the zone the export declares ####
  # The archived file keeps its text exactly as exported; the zone only
  # decides which moments its first and last readings were, for the filename
  # and the log. Read the same way Product 2 reads it
  if (is.null(tz)) {
    tz <- hobo_declared_tz(names(data)[datetime_col])
    if (is.na(tz)) {
      tz <- PROJECT_TZ
      cat("  ! The date column declares no timezone - read as ", PROJECT_TZ, "\n", sep = "")
    }
  }
  parsed <- tryCatch(
    coerce_datetime_flexible(data[[datetime_col]], tz),
    error = function(e) {
      cat("\n  X Could not parse the date column '",
          names(data)[datetime_col], "':\n    ", conditionMessage(e), "\n", sep = "")
      NULL
    }
  )

  if (is.null(parsed)) return(NULL)

  valid <- parsed[!is.na(parsed)]
  if (length(valid) == 0) {
    cat("\n  X The date column contained no readable dates.\n")
    return(NULL)
  }

  #### What interval was this logger actually recording at? ####
  # The timestamps are the ground truth. A logger set to a shorter interval
  # than intended fills its memory sooner and stops early - which is exactly
  # how a month of record goes missing without anything announcing it.
  # Median rather than mean, so a single gap does not skew the answer.
  observed_interval <- NA_real_
  if (length(valid) > 2) {
    diffs <- as.numeric(diff(sort(valid)), units = "mins")
    diffs <- diffs[diffs > 0]
    if (length(diffs) > 0) observed_interval <- stats::median(diffs)
  }

  list(
    data = data,
    datetime_col = names(data)[datetime_col],
    start = min(valid),
    end = max(valid),
    n_records = nrow(data),
    observed_interval = observed_interval
  )
}


#' Interactive local data ingest workflow
#'
#' Called at the end of ui_log_download() for devices whose data is offloaded
#' by hand. Can also be called directly to resume a pending ingest.
#'
#' @param station_id Character. Station being ingested
#' @param device_serial Character. Device serial number
#' @param station_type Character. e.g. "hydro", "vwc"
#' @param mfger Character. Manufacturer, decides which instructions to show
#' @param field_visit_date Date. Date of the field visit
#' @param logged_by Character. Initials
#' @param resume_stage Character. Stage to resume at, or NULL to start fresh
#' @return TRUE if data was archived, FALSE if deferred, NULL if quit
ui_ingest_local_data <- function(station_id, device_serial, station_type,
                                 mfger, field_visit_date, logged_by,
                                 resume_stage = NULL) {

  cat("\n============================================\n")
  cat("  Archive Downloaded Data\n")
  cat("============================================\n\n")
  cat("Station: ", station_id, "\n", sep = "")
  cat("Device:  ", device_label(device_serial, station = station_id), "\n\n", sep = "")

  #### Resolve paths ####
  raw_dir     <- get_raw_dir(mfger)
  shuttle_dir <- get_shuttle_dir()
  # The export is saved under the logger's own name - "<device name>.csv",
  # which HOBOware offers for "<device name>.hobo", so it saves without
  # typing. It used to be "<serial>_raw_temp.csv", typed by hand, so that an
  # abandoned export could never be taken for another logger's; the reader
  # checks the serial inside the file and refuses a mismatch, which does that
  # job. See export_file_name() and find_export()
  temp_file   <- NA_character_
  temp_path   <- NA_character_

  if (!dir.exists(raw_dir)) dir.create(raw_dir, recursive = TRUE)

  #### Which instruction set ####
  is_hobo <- is_hobo_device(mfger)
  instructions <- if (is_hobo) HOBO_EXPORT_INSTRUCTIONS else
                                ZENTRA_LOCAL_EXPORT_INSTRUCTIONS

  #### Stage 1 - offload gate ####
  if (is.null(resume_stage) || resume_stage == "awaiting_offload") {

    gate <- if (is_hobo) HOBO_OFFLOAD_GATE else ZENTRA_OFFLOAD_GATE

    offloaded <- ui_yes_no(gate)
    if (offloaded == "Q") return(invisible(NULL))

    if (offloaded == "N") {
      directions <- if (is_hobo) HOBO_OFFLOAD_DIRECTIONS else
                                 ZENTRA_OFFLOAD_DIRECTIONS

      if (is_hobo && !dir.exists(shuttle_dir)) {
        dir.create(shuttle_dir, recursive = TRUE)
      }

      cat(fill_instructions(directions,
                            shuttle_dir = shuttle_dir,
                            raw_dir     = raw_dir))

      add_pending_ingest(station_id, device_serial, field_visit_date,
                         logged_by, "awaiting_offload",
                         notes = "Data not yet offloaded from logger")

      cat("This download has been recorded as unfinished. You will be\n")
      cat("reminded every time you open the metadata manager.\n\n")
      cat("Nothing has been written to the download log - that happens only\n")
      cat("once the data is genuinely archived.\n\n")
      return(invisible(FALSE))
    }

    #### Stage 2 - shuttle drop (HOBO only) ####
    if (is_hobo) {
      if (!dir.exists(shuttle_dir)) dir.create(shuttle_dir, recursive = TRUE)

      cat("\nThe shuttle readout folder belongs here:\n\n")
      cat("     ", shuttle_dir, "\n\n", sep = "")

      dropped <- ui_yes_no("Can you confirm the readout folder is there?")
      if (dropped == "Q") return(invisible(NULL))

      if (dropped == "N") {
        add_pending_ingest(station_id, device_serial, field_visit_date,
                           logged_by, "awaiting_shuttle_drop",
                           notes = "Readout folder not yet filed")
        cat("\nRecorded as unfinished. You will be reminded.\n\n")
        return(invisible(FALSE))
      }
    }
  }

  #### Stage 3 - export loop ####
  repeat {

    # The HOBOware name recorded for this device is the filename to look for.
    # Naming it removes the guesswork from a folder of cryptically-named files.
    # The name of the deployment offloaded - the logger at this station on
    # the visit's day. A logger that served elsewhere before carried another
    # name there
    meta_row <- load_zentra_metadata()
    uid <- resolve_deployment(device_serial, station_id, field_visit_date, meta_row)
    device_name <- meta_row$device_name[match(uid, meta_row$unique_id)]
    
    device_file <- if (!is.na(device_name) && nzchar(trimws(device_name))) {
      paste0(device_name, ".hobo")
    } else {
      "(name not recorded - check the device serial in HOBOware)"
    }
    temp_file <- export_file_name(device_name, device_serial)
    temp_path <- file.path(raw_dir, temp_file)
    
    cat(fill_instructions(instructions,
                          shuttle_dir = shuttle_dir,
                          raw_dir     = raw_dir,
                          temp_file   = temp_file,
                          station_id  = station_id,
                          device_file = device_file))
    cat("\n")

    # Anchor: nothing machine-generated lands in the data root while we wait
    # here, so anything newer than this is the user's own save.
    anchor <- Sys.time()

    cat("When you have saved the file, press ENTER.\n")
    readline()

    #### Scan for it ####
    found <- find_export(raw_dir, temp_file, device_serial, since = anchor)
    if (!is.na(found$path) && found$how != "newest") {
      temp_path <- found$path
      break
    }
    # Not under its name, but a CSV saved here since the instructions were
    # shown: offered, and used only on a yes. The serial inside it is still
    # checked when it is read
    if (!is.na(found$path)) {
      cat("\n", temp_file, " is not in the folder, but this was saved there since:\n\n", sep = "")
      cat("     ", basename(found$path), "  (", format(file.mtime(found$path), "%H:%M"), ")\n\n", sep = "")
      if (ui_yes_no("Use this file?", allow_quit = FALSE) == "Y") {
        temp_path <- found$path
        break
      }
    }

    #### Not found ####
    cat("\n--------------------------------------------\n")
    cat("Could not find the expected file:\n\n")
    cat("     ", temp_path, "\n\n", sep = "")

    # An export abandoned earlier at this station leaves a temp file for a
    # DIFFERENT logger sitting in the same folder. Naming it is more useful
    # than letting the user wonder why the folder looks full.
    other_temps <- list.files(raw_dir, pattern = "\\.csv$", ignore.case = TRUE)
    other_temps <- setdiff(other_temps, temp_file)

    if (length(other_temps) > 0) {
      cat("There are unfinished exports for other loggers:\n")
      for (f in other_temps) cat("     ", f, "\n", sep = "")
      cat("\nThose belong to a different logger and are not this one. Resume\n")
      cat("them from the main menu, or delete them if they are stale.\n\n")
    }

    candidates <- find_recent_file_in_data_root(anchor)

    if (nrow(candidates) == 0) {
      cat("No file appears to have been saved anywhere in the data root\n")
      cat("since these instructions were shown. It looks like the export\n")
      cat("did not complete.\n\n")
    } else {
      cat("The most recently modified file in the data root is:\n\n")
      cat("     ", candidates$path[1], "\n", sep = "")
      cat("     modified ", candidates$mtime[1], "\n\n", sep = "")
      cat("This MAY be the file you just exported - or it may be unrelated.\n")
      cat("Check the path and timestamp against what you actually saved.\n")
      cat("Do not delete it unless you are certain it is yours.\n\n")
      cat("Stray files in the data tree cause confusion later, and a\n")
      cat("half-named export can be mistaken for real archived data.\n\n")
    }

    cat("  1. Retry the scan (I'll deal with the file myself)\n")
    cat("  2. Stop here and finish later\n\n")

    choice <- trimws(readline("Choose (1-2): "))

    if (choice == "2") {
      add_pending_ingest(station_id, device_serial, field_visit_date,
                         logged_by, "awaiting_temp_csv",
                         notes = "Export not completed")
      cat("\nRecorded as unfinished. You will be reminded.\n\n")
      return(invisible(FALSE))
    }
  }

  #### Stage 4 - read and confirm ####
  repeat {

    parsed <- read_exported_csv(temp_path, expected_serial = device_serial)

    if (is.null(parsed)) {
      cat("\n  1. Try the export again\n")
      cat("  2. Stop here and finish later\n\n")
      choice <- trimws(readline("Choose (1-2): "))
      if (choice == "2") {
        add_pending_ingest(station_id, device_serial, field_visit_date,
                           logged_by, "awaiting_temp_csv",
                           notes = "Exported file could not be read")
        return(invisible(FALSE))
      }
      file.remove(temp_path)
      return(invisible(ui_ingest_local_data(station_id, device_serial, station_type,
                                  mfger, field_visit_date, logged_by,
                                  resume_stage = "awaiting_temp_csv")))
    }

    # Serial only - no station. Product 1 records what the DEVICE measured;
    # which station that was is applied at Product 2, where it can be corrected
    # without touching the archive.
    final_name <- build_raw_filename(parsed$start, parsed$end,
                                     ext = "rds", device_serial = device_serial)

    cat("\n--------------------------------------------\n")
    cat("Read ", basename(temp_path), "\n\n", sep = "")
    cat("  Station:       ", station_id, "\n", sep = "")
    cat("  Date column:   ", parsed$datetime_col, "\n", sep = "")
    cat("  First record:  ", format(parsed$start, "%Y-%m-%d %H:%M:%S"), "\n", sep = "")
    cat("  Last record:   ", format(parsed$end,   "%Y-%m-%d %H:%M:%S"), "\n", sep = "")
    cat("  Records:       ", format(parsed$n_records, big.mark = ","), "\n\n", sep = "")

    check_raw_overlap(start = parsed$start, end = parsed$end, dir = raw_dir,
                      device_serial = device_serial)

    #### Do the readings fall inside this station's deployment? ####
    #
    # The useful check, now that a retired station can be chosen: readings
    # from before a station existed, or long after it was last seen, mean the
    # wrong station or the wrong file. Status alone would not catch that, and
    # blocking on status would refuse the legitimate case - a logger offloaded
    # after the station it served was decommissioned.
    #
    # A warning rather than a refusal. The operator has the file in front of
    # them and knows things the metadata does not.
    dep <- tryCatch({
      mm <- load_zentra_metadata()
      mm[mm$station_id == station_id & mm$device_serial == device_serial, ]
    }, error = function(e) NULL)

    if (!is.null(dep) && nrow(dep) > 0) {
      deployed <- min(dep$deploy_datetime, na.rm = TRUE)
      terminal <- TERMINAL_STATUSES
      ended <- if (all(tolower(dep$status) %in% terminal)) {
        suppressWarnings(max(dep$end_datetime, na.rm = TRUE))
      } else as.POSIXct(NA)

      # As instants: the file's times and the metadata's carry different zone
      # labels, which newer R warns about though the comparison is right
      before <- !is.na(deployed) && as.numeric(parsed$start) < as.numeric(deployed) - 86400
      after  <- !is.na(ended) && as.numeric(parsed$end) > as.numeric(ended) + 86400

      if (before || after) {
        cat("\u26a0\ufe0f  These readings sit outside the recorded deployment\n\n")
        if (before) {
          cat("     first record ", format(parsed$start, "%Y-%m-%d"),
              " is before ", station_id, " was deployed (",
              format(deployed, "%Y-%m-%d"), ")\n", sep = "")
        }
        if (after) {
          cat("     last record ", format(parsed$end, "%Y-%m-%d"),
              " is after its deployment ended (",
              format(ended, "%Y-%m-%d"), ")\n", sep = "")
        }
        cat("\n     Usually this means the wrong station or the wrong file.\n")
        cat("     It can also mean the deployment dates need correcting.\n\n")
      }
    }

    #### Does the logger's actual interval match what metadata records? ####
    # The deployment the readings belong to: the one serving at this station
    # when the file ends. Its interval, not the first row's - a logger
    # deployed here twice may have been set differently each time
    meta_now <- load_zentra_metadata()
    uid <- resolve_deployment(device_serial, station_id, parsed$end, meta_now)
    dev_row <- meta_now[meta_now$unique_id %in% uid, ]
    recorded_interval <- if (nrow(dev_row) > 0) dev_row$interval_min[1] else NA

    if (!is.na(parsed$observed_interval) && !is.na(recorded_interval) &&
        abs(parsed$observed_interval - recorded_interval) > 0.5) {

      cat("--- LOGGING INTERVAL MISMATCH ---\n\n")
      cat("  This file was recorded at ", parsed$observed_interval,
          "-minute intervals.\n", sep = "")
      cat("  Metadata says this device logs every ", recorded_interval,
          " minutes.\n\n", sep = "")

      if (parsed$observed_interval < recorded_interval) {
        cat("  A shorter interval fills the logger's memory sooner, so it may\n")
        cat("  have stopped recording before you next visited. Check the last\n")
        cat("  record date above against the visit date.\n\n")
      }

      cat("  Consider relaunching this logger at ", recorded_interval,
          " minutes on the next\n  field visit.\n\n", sep = "")
      cat("  This file will also need resampling to a common interval during\n")
      cat("  processing - the archived record keeps its original timestamps.\n\n")

      cat("  interval_min is left as it is. It records what the logger is\n")
      cat("  MEANT to be set to, not what went wrong on one deployment.\n\n")
    }

    #### Did the record stop before the visit? ####
    # last_record_date against last_visit is how a gap announces itself for a
    # local device. Nothing else would mention it: the file archives cleanly,
    # the log row looks normal, and the missing month is simply absent.
    days_short <- suppressWarnings(as.numeric(
      difftime(as.Date(field_visit_date), as.Date(parsed$end), units = "days")))

    if (!is.na(days_short) && days_short > 2) {
      cat("--- RECORD ENDS BEFORE THE VISIT ---\n\n")
      cat("  Last record: ", format(parsed$end, "%Y-%m-%d %H:%M"), "\n", sep = "")
      cat("  Visited:     ", format(as.Date(field_visit_date), "%Y-%m-%d"),
          "\n", sep = "")
      cat("  Gap:         ", round(days_short), " days\n\n", sep = "")
      cat("  The logger stopped before you got there - full memory, flat\n")
      cat("  battery, or a failure. That period has no data and cannot be\n")
      cat("  recovered.\n\n")
    }

    cat("Proposed filename:\n")
    cat("     ", final_name, "\n\n", sep = "")

    confirmed <- ui_yes_no("Does this look correct?")
    if (confirmed == "Q") return(invisible(NULL))

    if (confirmed == "Y") break

    #### Not correct - most likely the wrong .hobo file was opened ####
    cat("\nIf the dates are wrong, the most likely cause is that a different\n")
    cat("logger's file was opened in HOBOware.\n\n")
    cat("  1. Delete this export and try again\n")
    cat("  2. Stop here and finish later\n\n")

    choice <- trimws(readline("Choose (1-2): "))

    if (choice == "2") {
      add_pending_ingest(station_id, device_serial, field_visit_date,
                         logged_by, "awaiting_temp_csv",
                         notes = "Export produced unexpected date range")
      cat("\nRecorded as unfinished. The temporary file has been left in\n")
      cat("place at:\n     ", temp_path, "\n\n", sep = "")
      return(invisible(FALSE))
    }

    file.remove(temp_path)
    return(invisible(ui_ingest_local_data(station_id, device_serial, station_type,
                                mfger, field_visit_date, logged_by,
                                resume_stage = "awaiting_temp_csv")))
  }

  #### Stage 5 - hand off to the non-interactive writer ####
  result <- archive_local_data(
    station_id    = station_id,
    device_serial = device_serial,
    csv_path      = temp_path,
    parsed        = parsed,
    final_name    = final_name,
    raw_dir       = raw_dir
  )

  if (!isTRUE(result$success)) {
    cat("\n  X ", result$message, "\n", sep = "")
    add_pending_ingest(station_id, device_serial, field_visit_date,
                       logged_by, "awaiting_rename",
                       notes = result$message)
    cat("\nRecorded as unfinished. You will be reminded.\n\n")
    return(invisible(FALSE))
  }

  for (line in result$messages) cat("+ ", line, "\n", sep = "")
  for (line in result$warnings) cat("!  ", line, "\n", sep = "")

  cat("\n+ Data archived.\n\n")
  return(invisible(TRUE))
}


#' Archives an exported data file - no prompting, no console dependency
#'
#' The writing half of the local ingest workflow, deliberately separated from
#' the interactive half so a future GUI can call it directly rather than
#' reimplementing it. Takes values, returns a result; never asks a question.
#'
#' Order matters here. The RDS is written first and confirmed on disk before
#' the CSV is deleted, so a failure never destroys the only copy. The
#' archive-asserting writes - download_log and last_record_date - come last,
#' once the file is genuinely in the archive and the claim is true.
#'
#' @param station_id Character. Station ID
#' @param device_serial Character. Device serial number
#' @param csv_path Character. Path to the exported CSV to archive
#' @param parsed List. Output of read_exported_csv()
#' @param final_name Character. Filename from build_raw_filename()
#' @param raw_dir Character. Directory to archive into
#' @return List with success (logical), message (character), messages and
#'   warnings (character vectors for the caller to display)
archive_local_data <- function(station_id, device_serial, csv_path, parsed,
                               final_name, raw_dir) {

  messages <- character(0)
  warnings <- character(0)

  final_path <- file.path(raw_dir, final_name)
  filepath_relative <- path_relative_to(final_path)
  already_logged <- tryCatch(filepath_relative %in% load_download_log()$filepath,
                             error = function(e) FALSE)

  #### Never over an archived file ####
  # A manual offload's name carries no fetch stamp, so the same span offloaded
  # twice - a re-export, a resumed task - lands on the same name. The archive
  # is never overwritten: the same readings again are already archived, and
  # different ones under that name need a person to look
  if (file.exists(final_path)) {
    same <- tryCatch(identical(readRDS(final_path), parsed$data), error = function(e) FALSE)
    if (!same) {
      return(list(success = FALSE,
                  message = paste0(final_name, " is already archived, with different readings. ",
                                   "Nothing was written - compare the two before going on"),
                  messages = messages, warnings = warnings))
    }
    messages <- c(messages, paste0("Already archived, identical: ", final_name))
  } else {
    #### Write the RDS ####
    saved <- tryCatch({
      saveRDS(parsed$data, final_path)
      TRUE
    }, error = function(e) {
      conditionMessage(e)
    })

    if (!isTRUE(saved)) {
      return(list(success = FALSE,
                  message = paste0("Could not save the RDS file: ", saved),
                  messages = messages, warnings = warnings))
    }

    if (!file.exists(final_path)) {
      return(list(success = FALSE,
                  message = "RDS file was not found on disk after writing",
                  messages = messages, warnings = warnings))
    }

    messages <- c(messages, paste0("Saved: ", final_name))
  }

  #### Only now is it safe to remove the CSV ####
  if (file.exists(csv_path)) {
    file.remove(csv_path)
    messages <- c(messages, "Removed temporary CSV")
  }

  #### Archive-asserting writes ####
  log_entry <- data.frame(
    # UTC: a run timestamp could be recorded anywhere. start_date and end_date
    # below stay in the logger's own local time, which is what the .hobo file
    # carries and what a person reading the log expects.
    timestamp_utc = format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC"),
    run_id        = NA_character_,          # a manual ingest is no run
    device_serial = device_serial,
    start_date    = format_datetime_safe(parsed$start),
    end_date      = format_datetime_safe(parsed$end),
    n_records     = parsed$n_records,
    filepath      = filepath_relative,
    download_type = "manual",
    stringsAsFactors = FALSE
  )


  # By column name, through the data layer: written by position, this row
  # once lacked run_id and device_serial, and its values landed two columns
  # early
  logged <- if (already_logged) TRUE else tryCatch({
    append_rows("download_log", log_entry)
    TRUE
  }, error = function(e) conditionMessage(e))

  # Archived but not logged is not done: the file would sit in the archive
  # with nothing recording it. The task stays open, and resuming it finds the
  # file already there and logs it
  if (!isTRUE(logged)) {
    return(list(success = FALSE,
                message = paste0("Archived as ", final_name, ", but the download log could not ",
                                 "be written: ", logged),
                messages = messages, warnings = warnings))
  }
  messages <- c(messages, if (already_logged) "Already in download_log.csv"
                          else "Logged to download_log.csv (manual)")

  #### Clear the pending row - the workflow is complete ####
  clear_pending_ingest(station_id, device_serial)

  list(success = TRUE, message = "Data archived",
       messages = messages, warnings = warnings)
}


