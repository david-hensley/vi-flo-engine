################################################################################
# station_match_functions.R - stations named the short way                     #
#                                                                              #
# Every function that takes stations takes them this way. A term can be:      #
#                                                                              #
#   a station           sr1_hydro                                              #
#   a site              SR1 - every station there                              #
#   a site's letters    sr  - every Salt River site, SR1 and SR2; the letters  #
#                       must match whole, so sr is not srl1                    #
#   a type              hydro - every hydro station, across sites              #
#   an island           stx, stt or stj, by where the station is: St. Croix    #
#                       below 18 N; St. Thomas north of it and west of         #
#                       64.813982 W; St. John north and east                   #
#                                                                              #
# Any capitals. Terms of one kind add up - c("sr1", "sr2") is both sites, and  #
# a station, a site and a site's letters are all one kind, places. Different  #
# kinds narrow - c("sr", "hydro") is every Salt River hydro station, and       #
# c("stx", "weather") every St. Croix weather station.                         #
################################################################################

ISLAND_LAT <- 18
STT_STJ_LON <- -64.813982

#' The island a point is on, by the network's rule
#'
#' @param lat,lon Numeric. WGS 84 degrees
#' @return Character: "stx", "stt" or "stj"; NA where either is missing
island_of <- function(lat, lon) {
  ifelse(is.na(lat) | is.na(lon), NA_character_,
         ifelse(lat < ISLAND_LAT, "stx", ifelse(lon < STT_STJ_LON, "stt", "stj")))
}

#' Every station, with what it can be named by
#'
#' @param meta Data frame. device_metadata; read when NULL
#' @return Data frame: station_id, site, letters, type, island - one row per station
station_terms <- function(meta = NULL) {
  if (is.null(meta)) meta <- load_zentra_metadata()
  meta <- meta[!is.na(meta$station_id) & nzchar(meta$station_id), , drop = FALSE]
  ids <- sort(unique(meta$station_id))
  first <- function(x) { x <- x[!is.na(x) & nzchar(as.character(x))]; if (length(x)) x[1] else NA }
  rows <- lapply(ids, function(id) {
    m <- meta[meta$station_id == id, , drop = FALSE]
    site <- tolower(first(m$site))
    if (is.na(site)) site <- tolower(sub("_.*$", "", id))
    lat <- suppressWarnings(as.numeric(first(m$lat)))
    lon <- suppressWarnings(as.numeric(first(m$lon)))
    data.frame(station_id = id, site = site, letters = sub("[0-9]+$", "", site),
               type = tolower(first(m$station_type)), island = island_of(lat, lon),
               stringsAsFactors = FALSE)
  })
  do.call(rbind, rows)
}

#' The stations a set of terms names
#'
#' @param terms Character. Stations, sites, a site's letters, types, islands -
#'   any mix, any capitals
#' @param meta Data frame. device_metadata; read when NULL
#' @return Character. Station IDs, in alphabetical order. Stops, naming what
#'   there is, for a term that names nothing
match_stations <- function(terms, meta = NULL) {
  if (is.null(terms) || !length(terms)) return(NULL)
  st <- station_terms(meta)
  terms <- unique(tolower(trimws(as.character(terms))))
  kind_of <- function(t) {
    if (t %in% tolower(st$station_id) || t %in% st$site || t %in% st$letters) "place"
    else if (t %in% st$type) "type"
    else if (t %in% c("stx", "stt", "stj")) "island"
    else NA_character_
  }
  kinds <- vapply(terms, kind_of, "")
  # A full station ID the metadata does not hold - a station before its rows,
  # or one only the data knows - is still taken as itself, as it always was
  literal <- is.na(kinds) & grepl("_", terms)
  kinds[literal] <- "literal"
  if (any(is.na(kinds))) {
    stop("No station, site, type or island is called ",
         paste0("'", terms[is.na(kinds)], "'", collapse = ", "), ".\n",
         "Sites: ", paste(sort(unique(toupper(st$site))), collapse = ", "), "\n",
         "Types: ", paste(sort(unique(stats::na.omit(st$type))), collapse = ", "), "\n",
         "Islands: stx, stt, stj", call. = FALSE)
  }
  keep <- rep(TRUE, nrow(st))
  if (all(kinds == "literal")) keep <- rep(FALSE, nrow(st))
  for (k in setdiff(unique(kinds), "literal")) {
    t <- terms[kinds == k]
    keep <- keep & switch(k,
      place  = tolower(st$station_id) %in% t | st$site %in% t | st$letters %in% t,
      type   = st$type %in% t,
      island = !is.na(st$island) & st$island %in% t)
  }
  out <- st$station_id[keep]
  if (all(kinds %in% c("place", "literal"))) out <- union(out, terms[kinds == "literal"])
  if (!length(out)) {
    stop("No station is all of ", paste0("'", terms, "'", collapse = ", "),
         " - each names stations, but none together", call. = FALSE)
  }
  sort(out)
}

#' The one station a set of terms names
#'
#' For a function that returns one station's table, such as read_product().
#'
#' @inheritParams match_stations
#' @return Character. One station ID; stops, naming them, if the terms name more
match_station <- function(terms, meta = NULL) {
  s <- match_stations(terms, meta)
  if (length(s) > 1) {
    stop(paste0("'", terms, "'", collapse = ", "), " names ", length(s), " stations: ",
         paste(s, collapse = ", "), ". Narrow it to one - c(\"sr1\", \"hydro\"), say", call. = FALSE)
  }
  s
}
