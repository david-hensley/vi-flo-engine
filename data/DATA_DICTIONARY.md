# Data Dictionary

Explanation of data files and formats

---

## Rules

Every table below follows the same six rules. They are what keep the
metadata from drifting, so a change that would break one is a change to
discuss before making.

1. **Identity.** A row about a deployment carries its `unique_id`. A serial
   number appears only where a row is about a physical logger's own record -
   `download_log.csv`, `known_unattributed.csv` - since a logger's record can
   span several deployments, and deciding which deployment owns which reading
   is Product 2's job.
2. **Store observations and decisions; compute everything else.** A value that
   can be worked out from another table is worked out when it is needed, never
   kept as a copy. A copy can only drift. See *Computed, not stored* below.
3. **One kind of writer per table.** Each table is written either by a person,
   through the metadata manager, or by the machine - never both.
4. **Times.** When something was *written* is UTC, and the column says so:
   `_utc`. When something happened *in the field* - a reading, a deployment, a
   visit - is project-local. See *Which times are local, and which are UTC*.
5. **Fixed vocabularies are defined once,** in code, and every workflow and
   check reads that one definition: statuses, maintenance actions, survey
   quantities and points, port statuses.
6. **Unknown is blank, never a placeholder.** A plausible invented value looks
   authoritative and will never be questioned. The one documented exception is
   the fetch stamp on the full-history export rows of `download_log.csv`.

---

## Metadata

`metadata/internal/`, a git repository of its own - `vi-flo-engine-metadata`
on GitHub - holding the tables below and nothing else. Git, not Box, carries
it between machines, and every version of every table is a commit.

The data root's `backup/` holds one file, `metadata_backups_before_git.zip`:
the copies the data layer kept of each table before a session changed it,
from before the metadata moved into git on 29 November 2026. Kept for
reference; nothing writes to the folder.

### `device_metadata.csv`

One row per deployment: a device, at a station, for a span of time. Written
only by a person, through the metadata manager. This is the network's master
sheet - everything decided about what is deployed where, since when, and in
what state.

* `unique_id`: Identifies unique combination of device, station deployment, and location

  * Initial letter 'z' for Zentra data loggers, 'h' for Hobo data loggers
* `watershed`: Name of broad watershed area, usually literal. Named after the largest DOWNSTREAM gut or the bay it reaches (e.g. Caledonia, Salt River, Dorothea) - so that a watershed is identified by where its water goes rather than by whichever tributary was instrumented first. The main stem carries the watershed's name all the way to its headwaters, even where it goes by other names locally. Bethlehem is the one exception. Other names for each watershed and its parts, and the reasons for each choice, are in `docs/PLACE_NAMES.md`
* `area`: Sub-watershed area name if applicable. Often a tributary basin name - e.g. Adventure, the western branch of the Bethlehem watershed, which USGS and DPNR call River Gut. VI-FLO's area names do not always match other sources; see `docs/PLACE_NAMES.md`. At UVI, which is a campus rather than a watershed, an area is a project on the campus, e.g. Breadfruit.
* `site_full`: Full English name of the site including numeric. Lower numbers indicate a higher topographic position in the watershed.

  * If new sites are established between two integers, decimals must be used e.g. Salt River 0.5
  * Sites are theoretically unified areas of several station deployments e.g. stream gauge, weather station, soil moisture
  * A number is required. Some sites may be established in a downstream area with the possibility of upstream sites in the future, in such cases a Site Name 2 with no Site Name 1 may exist.
  * A site established alone, with no others in its watershed yet, takes 1 if it sits in an upland area and 2 if lowland - leaving room on whichever side the network is likely to grow
* `site`: Standard abbreviation of full site name.

  * This is two or three letters for the watershed plus one letter for area if necessary.
  * Three letters maximum, followed by numbers e.g. sr1, sr0.5, dor1.
  * Three letters must not be used for watershed abbreviation unless it is certain no "area" will exist for that watershed e.g. Dorothea -> dor. (Would apply mainly to small watersheds)
* `station_type`: Type of information collected by a station, weather, vwc (soil moisture), hydro (stream gauge), pond (pond gauge), etc.
* `station_id`: Concatenates site name and station type for a unique ID for a station
* `device_serial`: Manufacturer's serial number for the device. One logger can appear on several rows - one per deployment it has served, and on a shared ZL6, one per station it serves at the same time. A serial therefore never identifies a row on its own; `unique_id` does
* `device_role`: `primary`, `secondary` or `tertiary`, for paired water level loggers at a hydro station. The primary is the ANCHOR: the logger against which every other logger at the station is surveyed, where flow is gauged, and the position kept long-term even through replacements. Normally that is the downstream logger, but role is not position and nothing requires it - upstream and downstream come from the surveys, and slope does not depend on which end is primary. A role changes only when the anchor deliberately moves.
* `device_name`: The name written into the device itself - on a HOBO when it is launched, on a ZL6 in ZentraCloud. It changes from time to time, so each row records the name the logger carried during that deployment. It is how a person keeps track of a logger, and how loggers are referred to in reports
* `mfger`: Manufacturer of device e.g. Meter, HOBO, etc. Onset loggers are recorded as `HOBO` - that is what they are called operationally, what the software is named, and what the file extension says. `Onset` is still accepted on input as an alias
* `model`: Device model e.g. `U20-001-01`, `ZL6`. This determines what the numbers mean - a HOBO U20-001-01 is the 9 m range version and the -04 is 4 m, so without it you cannot tell whether a pressure reading is in spec or off the end of the sensor
* `lat`: Latitude of deployment
* `lon`: Longitude of deployment
* `elev`: Ground elevation at these coordinates, in meters, looked up from a DEM - on every row, whatever the station type or role. At a paired gauge every logger carries the primary's, copied rather than looked up again, so that DEM noise can never put a few centimeters between rows describing one place - RB C included, though it has coordinates of its own. It serves where an approximate absolute elevation is enough, such as correcting barometric pressure at a weather station. It is NOT used for the difference between two loggers: a hydraulic slope needs the difference measured in the field, which is recorded in `surveys.csv`, where the shared datum error cancels
* `elev_source`: Where the elevation came from. This matters because the values are not comparable in quality:

  * `usgs_3dep_1m`: USGS Elevation Point Query Service, 1 m lidar DEM. The default for US territories. In the Virgin Islands the source is the 2018 post-Maria lidar, on VIVD09, the Virgin Islands vertical datum (via GEOID12B) - not NAVD88, which does not extend here. A GNSS height converted with GEOID18 lands on the same datum, so the two compare to within a few centimeters, well inside the lidar's own vertical accuracy
  * `usgs_3dep_10m`, `usgs_3dep_30m`: The same service where lidar is unavailable and it falls back to coarser seamless data. The suffix is the resolution EPQS itself reported
  * `open_meteo`: Open-Meteo elevation API, a global product at roughly 90 m. Used only where USGS reports no coverage - outside US territory, such as the British Virgin Islands. Coarser than 3DEP by a wide margin, which is why it is recorded distinctly rather than lumped in as "a DEM"
  * `dem_manual`: Typed in after being looked up by hand on some DEM site. Use the SAME site for every station, or the values stop being comparable
  * `gnss`: Measured in the field with a GNSS receiver. Check whether the receiver reported orthometric or ellipsoidal height - in the Caribbean the two differ by tens of meters. An ellipsoidal height is converted with NGS GEOID18, H = h - N, from the NAD83(2011) ellipsoid to VIVD09, which puts it on the same datum as `usgs_3dep_1m`

  Blank means no elevation has been looked up yet
* `interval_min`: The TARGET logging interval in minutes - what the logger is meant to run at. A logger can run at another, and some HOBOs logged at 10 minutes for years: Product 2 brings any interval that divides the quarter hour onto its 15-minute grid, and records the interval each logger actually kept in its manifest
* `timezone`: Named time zone for R, "America/Puerto_Rico" for the Virgin Islands
* `deploy_datetime`: Date-time of actual deployment + functionality of sensor (an hour after initialization). For a station established before VI-FLO began in 2026 this is reconstructed rather than recorded: the device-level history of the 2021-2025 Ridge to Reef period was not kept at the time, and was recovered afterwards from logger exports, file boundaries and field notes. `record_confirmed.csv` marks the date each station came under VI-FLO's standards, so any deployment before it is reconstruction. The reasoning for each one is in docs/backfill/. See the provenance section of the README
* `end_datetime`: Date-time the deployment ended - the moment the logger left: its removal, or its replacement going in. Blank while the deployment is current, and required once its `status` is terminal. Set once, by the workflow that retires the row, and never moved by anything that happens at the station afterwards. Product 2 ends the deployment here, and the deployment's port windows close here
* `status`: Device status, set by a person. Never changed automatically - the machine may flag something worth a look, but the decision stays human.

  Active statuses describe how the device works and how its data reaches the archive:

  * `online`: Working, reports to the cloud over a cellular connection
  * `local`: Working, but out of cellular service. Data reaches the cloud only when offloaded on site (e.g. Bluetooth) and uploaded afterwards - though it may occasionally manage a connection on its own. Still API-downloadable, and a cloud subscription is required
  * `manual`: Working, but no cloud pathway at all. Data comes off by shuttle or cable and is archived by hand via the local ingest workflow
  * `defunct`: Broken or assumed lost, but still deployed

  An `online` logger that has gone quiet is not a status. The network to-do list and the doctor report flag any `online` logger with no contact in 14 days; whether that means anything is for a person to decide.

  Terminal statuses are historical markers and are excluded from active workflows. Each requires `end_datetime`:

  * `removed`: The device was taken out of the field. DEVICE-level and reversible - the station stands, and something may go back in. Use this when a logger comes out for repair, or when a position is left empty for now. Also covers a station whose sensors came out while the logger went elsewhere: when one ZL6 serves a weather and a vwc station and only the weather station relocates, the vwc station's sensors were removed even though the logger was not
  * `replaced`: Swapped for a new device at the same station. See the newer row for what took over
  * `relocated`: The station moved. See the newer row for where it went
  * `decommissioned`: STATION-level. Monitoring at this site has ended with no intention of resuming - in some cases its exact position is no longer known. Reactivation is possible and the workflow exists, because nobody knows the future; but a station expected to return should be `removed` instead. The distinction is intent, not permanence: `removed` means the position is waiting, `decommissioned` means it is not
* `last_visit`: Date of the most recent field visit to the station while this deployment was current. Written by the visit workflow at the same moment it writes the visit to `maintenance_log.csv`, and checked against it: it must equal the latest `field_visit_date` logged at the station within the deployment's span. Kept here, though the log holds it too, because it is the date most worth seeing at a glance. On a retired row it stays at the last visit before the deployment ended; when the deployment ended is `end_datetime`
* `metadata_approved`: Whether a human has confirmed that everything known about this station is recorded. This does NOT gate downloading - raw data is archived whatever the record says, because a Product 1 file applies no metadata at all. It gates ATTRIBUTION: readings are only assigned to a station whose configuration is known to be current. Applies to `manual` devices too, since their readings get attributed like any other. On a terminal row the value is frozen: it records what was confirmed while that deployment was current, which is what makes its archived data attributable
* `last_reviewed_utc`: When a human last answered that question, in UTC. The flag alone says someone once confirmed the record; it does not say whether that was this morning or in March, and a stale confirmation is worth less than a recent one. Updated whether the answer was yes or no - "I looked and something is missing" is as much a review as "I looked and it is fine". Blank means nobody has been asked yet

### Computed, not stored

These were once columns of `device_metadata.csv`. Each can be worked out from
a table that already holds it, so each is computed when it is needed - in the
network status, the to-do list, the doctor report - and never kept as a copy.

| Value | Worked out from |
|---|---|
| Last record - how current the data is | `end_date` of the newest Product 1 file attributed to the deployment, from `download_log.csv` |
| Last download | `timestamp_utc` of the newest row for the logger in `download_log.csv` |
| Battery | `battery` on the newest row for the logger in `download_log.csv` |
| Silent `online` logger | last record more than 14 days old |
| Cloud subscription expiry | not tracked - typed by hand it went stale, and the API's own subscription status has proved unreliable. ZentraCloud's account page is the record |
| Surveyed elevations, slope, sensor height | `surveys.csv` |

### `surveys.csv`

Measurements taken in the field with an instrument or a tape: one row per
number measured. Written only by a person, through the metadata manager.

Every row is a distance between two points, and reads as a sentence: "this
logger's `point` sits `value` above `relative_to`" - on this logger, or on the
logger named in `relative_to_id`. Nothing assumes a particular reference: a
survey is recorded against whatever it was actually measured from, so a new
way of surveying needs no new column and no new word for the quantity.

What is stored is what was measured. A distance between any other two points -
one logger's sensor relative to another's, say, which is what a hydraulic
slope needs - is computed by chaining rows, so that re-surveying one link
never leaves another value silently wrong. Where a chain cannot be completed,
the doctor report names the missing link.

* `station_id`: The station
* `unique_id`: The deployment measured
* `measured_on`: Date of the measurement, project-local
* `quantity`: What kind of distance, from a fixed list. The unit is part of the name:

  * `height_cm`: Vertical - how far `point` sits above `relative_to`, in centimeters. Negative means below: RB C's rebar top sits below RB-standby2's, so it is recorded as negative
  * `reach_m`: Distance from this logger to the logger in `relative_to_id`, measured ALONG THE CHANNEL, in meters. Always positive. `point` and `relative_to` are blank. On a straight reach the along-channel distance and the straight-line distance are the same; where the channel bends the straight line is shorter, and using it overestimates slope and therefore discharge
* `point`: The point measured, on this logger. Blank if what the instrument stood on was not recorded - the number is kept, and nothing pretends to know more
* `value`: The measured number, in the unit the quantity names
* `relative_to`: The point it was measured from. Blank under the same rule as `point`, and always blank for `reach_m`
* `relative_to_id`: The `unique_id` of the other logger when `relative_to` is on a different deployment - the secondary's rebar top relative to the primary's rebar top, say. Blank when both points are on this logger

  Points, for both `point` and `relative_to`:

  * `rebar`: the top of the logger's rebar
  * `sensor`: the logger's measuring point
  * `bed`: the streambed (or pond bed) at the logger
  * `ground`: the ground at the station's coordinates - the reference for a weather station's mounting height
  * `overflow`: the point at the pool's edge where it overflows and streamflow begins - the gauge of zero flow. How deep the pool must be before water flows is the overflow's height above the sensor, recorded directly or chained from other rows
* `method`: How it was measured: `laser`, `level` (a level and survey rod), `tape`, or `nominal` (a standard value, not measured - weather mounting height, normally 200 cm)

  A paired gauge surveyed by `laser` gives two rows, the secondary's rebar top relative to the primary's and the reach between them, from one export of a few shots. A rod with a fixed target stands on each logger's rebar top in turn, and the laser, on a tripod at one height, shoots both. The difference of the two vertical distances is the difference in rebar-top height; the reach follows from the two horizontal distances and the angle between their azimuths, as a straight line. Two tripod setups give two independent answers, and the rows hold their mean. Where the loggers are too far apart for one setup - RB C - the shots run out by turning points and back again: the two directions' disagreement is the loop's misclosure, the mean of the two is the height, and the reach is the length of the path the shots followed. Each row's `notes` name the file and which shots pair, upstream rebar first
* `carried_from`: Blank for a measurement made on this deployment. When a logger is replaced and a survey still holds - the same housing, the rebar did not move - the replacement workflow copies the row to the new deployment, keeping its original date and method, and records here the `unique_id` it was copied from. The row then reads truthfully: measured on that date, by that method, on the logger before this one
* `notes`: Free text - the raw file, conditions, anything worth knowing

What each station type needs, and what the to-do list shows as needing
survey when the current deployment lacks it - never recorded as missing, and
cleared by a measurement:

| Station type | Needs |
|---|---|
| weather | the sensor's height relative to the ground |
| hydro | the sensor's height relative to the bed, every logger |
| hydro, paired | a chain from each secondary's sensor to the primary's sensor, and a reach to the primary |
| pond | the sensor's height relative to the bed |

A height counts however it was recorded: directly or the other way round - a
sensor dug in below the bed is saved as the bed above the sensor - or chained
through other points, such as the sensor and the bed each measured from the
rebar top.
| vwc | nothing here - sensor depths are per port, `depth_cm` in `zentra_ports.csv` |

The overflow is surveyed only at some hydro stations, so it is never listed as
missing.

How Product 3 chooses among several surveys of the same distance over time is
decided with Product 3.


### Which times are local, and which are UTC

Two kinds of time appear in this archive and they follow different rules.

A **field time** belongs to a place. Every measurement timestamp, and every
field describing something that happened at a station - `deploy_datetime`,
`end_datetime`, `last_visit`, `field_visit_date`, `measured_on`, `valid_from`,
`valid_to`, `start_date`, `end_date` - is in project local time,
`America/Puerto_Rico`.

A **machine event** does not. When a row was written is a moment, not a place,
and a download can be triggered from anywhere, including a cloud runner. Every
such column is UTC and ends in `_utc`: `timestamp_utc`, `logged_utc`,
`started_utc`, `finished_utc`, `created_utc`, `updated_utc`,
`last_reviewed_utc`.

A Product 1 filename carries both: its span dates are reading times and are
local, while its fetch stamp is a machine event and is UTC.

Two practical traps follow from this.

`as.Date()` on a POSIXct converts to UTC unless given `tz`. A reading at 21:58
local becomes the following day, which is how two filenames once came to be
dated a day ahead of their own data.

A POSIXct assigned into a character column becomes its numeric epoch -
`1791468900` rather than `2026-10-08 10:15:00`. Format before assigning.
`validate_metadata()` checks for both.

### `zentra_ports.csv`

What is plugged into each port of a ZL6, and over what span. Written only by
a person, through the metadata manager.

Each row belongs to one deployment. On a ZL6 shared between two stations -
Dorothea Weather's ATMOS and dor1_vwc1's TEROS sensors on one logger - the
weather port's row points at the weather deployment and the TEROS ports' rows
at the vwc deployment, and that is how Product 2 knows which readings go to
which station.

An empty port has no row. The logger's internal channels - its battery, its
own barometer - need none either; the logger's own barometer counts for a
station while any of that station's ports on the logger is open.

* `unique_id`: The deployment the port serves. The logger's serial comes from that row
* `port`: Port number, 1-6
* `sensor`: Sensor model, e.g. `TEROS 10`, `ATMOS 41`
* `sensor_serial`: The sensor's serial number, as ZentraCloud reports it for the port - filled when the port is set up, if ZentraCloud can be asked. Blank where it was not reported. The to-do list says when ZentraCloud reports a different one on an open port: a sensor swapped without a port change
* `depth_cm`: Depth of a soil sensor, in centimeters. Blank where not applicable
* `status`: Blank for a working sensor, or:

  * `defunct`: the sensor has failed but is still plugged in. Its readings are kept and flagged
  * `excluded`: plugged in and recorded, but its readings are never ingested - a sensor that never produced anything worth keeping, such as the ECRN-50 rain gauges on the early vwc loggers. The row exists so the record of what was plugged in stays truthful
* `valid_from`: Date-time of the first valid reading (i.e. an hour after installation). Required
* `valid_to`: Date-time of the last valid reading. Blank while the sensor is in place. Both must fall within the deployment's span: from its `deploy_datetime`, to its `end_datetime` if it has one
* `note`: Free text, for whatever the sensor and depth do not say - a cut cable left in the logger, an experiment's layout. Added and changed in the metadata manager's *Review a station's record*

### `maintenance_log.csv`

One row per action at a station. Written only by a person, through the
metadata manager - by hand for routine actions, and by the workflows that
change the network for everything else.

* `logged_utc`: When the entry was written, in UTC
* `field_visit_date`: Date of the actual visit to the station, project-local
* `station_id`: The station
* `unique_id`: The deployment the entry concerns. Blank only for an entry about the station as a whole
* `action_type`: What was done, from a fixed list.

  Chosen by hand, for routine visits:

  * `inspection`, `cleaning`, `maintenance`, `battery`
  * `logger_relaunch`: HOBO only - a ZL6 is not launched and relaunched

  Written by the workflow that makes the change, and never chosen by hand:

  * `download`
  * `station_established`, `station_relocation`, `station_decommissioned`, `station_reactivated`
  * `device_added`, `device_replacement`, `device_removal`, `device_renamed`
  * `port_config_change`
  * `survey`: a visit on which measurements were taken. The numbers themselves are in `surveys.csv`, or, for a cross section, in its survey file
  * `flow_measurement`: discharge measured in the stream. The measurement itself is in `flow_measurements.csv`
  * `metadata_correction`, `metadata_deletion`
* `details`: Free text describing what was done
* `logged_by`: Initials of the person logging

### `download_log.csv`

One row per Product 1 file. Files are written once and never rewritten, so
each row points at exactly what one fetch or one offload returned. Written
only by the machine: the weekly job, and the HOBO ingest.

Keyed by the logger, not the deployment, because a Product 1 file is what a
physical logger recorded and can span deployments - the full-history exports
do. Which station each reading belongs to is decided at Product 2.

* `timestamp_utc`: When the download occurred, in UTC. Matches the fetch stamp in the filename, which is also UTC. The 26 `export` rows carry `2026-09-14 00:00:00`, the day the exports became Product 1, at midnight; their true fetch times are not known. It matches the stamp in their filenames and is kept so the two agree - the one documented exception to "unknown is blank"
* `run_id`: On an `automatic` row, the run in `run_log.csv` that fetched it. On a `manual` row, the ingest session that archived it - the files from one field trip share one. Blank on `export` rows
* `device_serial`: The logger the data came from. This is what identifies a Product 1 file
* `start_date`: Datetime of the first record in the file, in PROJECT LOCAL time
* `end_date`: Datetime of the last record in the file, in PROJECT LOCAL time
* `n_records`: Number of rows in the file
* `filepath`: Relative filepath within the data root
* `download_type`: How the data was obtained:

  * `automatic`: pulled through the ZentraCloud API
  * `manual`: offloaded by hand from a logger in the field
  * `export`: parsed from a ZentraCloud full-history export. These reach back before the API serves data, to 2021 in places - but the device-level history of that era was not systematically recorded, so attributing them rests on reconstruction rather than on a logged deployment. A user who wants nothing to do with that can filter on this column
* `battery`: The logger's battery percentage at the end of the file. Blank where the file carries none

Two downloads can overlap - a run repeated the same day, or a catch-up after a
failure. That is expected and is not corrected here: Product 1 records what
each fetch returned, and deduplication on timestamp happens at Product 2.

### `run_log.csv`

One row per run of the weekly job, on GitHub Actions or started on a machine. Written
only by the machine. HOBO ingests are not runs and do not appear here.

* `run_id`: Identifies the run. Its Product 1 files and their `download_log.csv` rows carry the same value
* `started_utc`, `finished_utc`: When the run began and ended, in UTC
* `job`: Which job ran, e.g. `zentra_download`
* `devices_seen`: Loggers the run considered
* `devices_fetched`: Loggers it downloaded new data for
* `devices_up_to_date`: Loggers that had nothing new
* `devices_errored`: Loggers whose download failed
* `rows_fetched`: Readings downloaded in all
* `status`: How the run ended, e.g. `ok`
* `message`: Anything the run had to say
* `machine`: Which computer ran it - `GitHub Actions` for GitHub's runner

### `record_confirmed.csv`

From when each station's record can be trusted - meaning: from when do we know
which logger was serving it, as a contemporaneous log rather than a
reconstruction from notes.

The ZentraCloud exports reach back to 2021, but device-level history of that
era was not systematically recorded. Attribution needs to know which station a
device served; before some point per station, that is weaker knowledge.

Where exactly is a judgment. It cannot be derived - the obvious rule, that an
entry written long after the visit it describes was reconstructed, fails
because some real entries were logged from field notes six months late.

* `station_id`: The station, or `(default)` for the backstop row
* `confirmed_from`: Date from which the record is trusted
* `reason`: Why that date - what makes it the boundary

A station absent from this file is confirmed from the default. The file holds
exceptions only; an entry for every station would be a list of rows saying
"yes, this one is fine".

Written through `review_station_records()`, which shows what is known about a
station before asking.

### `known_unattributed.csv`

Periods of readings that belong to no station and are explained: a logger in
an earlier experiment, one sitting in a shed, an accident before deployment.
A Product 2 build prints these as KNOWN, apart from the UNEXPLAINED readings
that need looking at. Every row is verified against the logger's record or a
written source; the story behind each is in `docs/backfill/README.md`. Kept
newest first. An absent file means none are known. Written only by a person,
through the metadata manager.

Keyed by the logger, because these readings belong to no deployment. A sensor
that belongs to a deployment but whose readings should never be used is a
different case: its port is `excluded` in `zentra_ports.csv`.

* `device_serial`: The logger
* `device_name`: Its name, for the reader. Not matched on
* `port`: One port, or blank for the whole logger. A port narrows a period so it cannot hide something new on the logger's other ports
* `from`, `to`: Project-local, `YYYY-MM-DD HH:MM:SS`. Blank `from` is the start of the logger's record; blank `to` means still open
* `reason`: Why these readings belong to no station
* `archive`: For a row covering a whole logger - no port, no dates - whether the download job keeps archiving it. `FALSE` for a logger on the ZentraCloud account that is not VI-FLO's, which the job then leaves alone. Blank on a period: archiving is a question about a whole logger

Two kinds of reading are recognized without a row here. Readings up to 7 days
before one of a logger's deployments, or in its first 24 hours, are AROUND
INSTALLATIONS: a desk launch, a test, the settling hour before a port's window
opens. Readings from a logger with no current deployment anywhere, after its
last one ended, are AFTER RETIREMENT: a logger in a shed or an office, still
reporting. The build's report counts both in a line, naming the retired
loggers, so a logger redeployed before its new station was entered still shows
up by name.

Rows are added through the metadata manager's *Explain unattributed readings*,
which offers what is waiting: loggers VI-FLO has no row for, and the
unexplained periods the last builds found (`unexplained.csv`).

### `unexplained.csv`

The unexplained episodes the Product 2 builds found, for *Explain unattributed
readings* to offer. Written only by the machine: a build replaces the rows of
the loggers and years it read and keeps the rest. An episode a
`known_unattributed.csv` row now covers is not offered again.

* `device_serial`: The logger
* `ports`: Its ports with readings in the episode, compact (`1-4, 8`)
* `first`, `last`: The episode's first and last reading, project-local
* `moments`: Distinct reading times in it
* `variables`: What was read
* `found_utc`: When the build found it

### `pending_ingest.csv`

Offloads that have been started but not finished - the data is still on the
shuttle, or the CSV has not been exported yet. Rather than leave a person to
remember, a row records where the workflow stopped, and the metadata manager
raises it every time it is opened. Nothing reaches `download_log.csv` until
the data is genuinely archived. Written only by a person, through the
metadata manager; a row is removed when its ingest completes.

* `created_utc`: When the row was written, in UTC
* `updated_utc`: When it last moved stage, in UTC
* `station_id`: The station
* `unique_id`: The deployment whose data is waiting
* `field_visit_date`: Date of the visit the data came off on, project-local
* `logged_by`: Initials of the person logging
* `stage`: Where the workflow stopped:

  * `awaiting_offload`: data still on the shuttle
  * `awaiting_shuttle_drop`: offloaded, readout folder not yet filed
  * `awaiting_temp_csv`: readout in place, CSV not yet exported
  * `awaiting_rename`: CSV made, file not yet archived
  * `awaiting_cloud_upload`: a `local` Zentra offloaded on site, not yet uploaded to ZentraCloud - until it is, the data exists only on the field device
* `notes`: Free text

### `snapshot_log.csv`

One row per offline snapshot that was made and passed its check - see
`make_snapshot()`. The to-do list reads it: a snapshot is due a month after
the last, or as soon as a release is tagged after it. Written only by
`make_snapshot()`.

* `made_utc`: When it was made, in UTC
* `machine`: The computer that made it
* `release`: The newest release tag when it was made - the version it is stamped with
* `engine_commit`: The engine's commit at the time
* `metadata_commit`: The metadata's commit it holds
* `folder`: Its folder on the drive, under `VI-FLO snapshots/`
* `files`, `bytes`: How much of the data root it holds


## Station photos

`photos/station_photos/`, outside the metadata: photographs are never edited,
only added to, and do not belong in the metadata's history.

* One photo per station per visit: the station as it was found, before
  anything was done to it. A new station is the exception, its photo taken
  once the installation is finished
* Named `station_id_YYYY-MM-DD`, the visit's date, with the photo's own
  extension - `sr1_hydro_2026-11-25.jpg`. One name per station and day; an
  existing photo is never overwritten
* At a paired gauge, each logger gets its own photo, lettered by its role at
  the time of the visit: `station_a_date` for the primary, `_b` for the
  secondary, `_c` for a tertiary - `fb2_hydro_a_2026-10-28.jpeg`. A photo
  under the station's plain name, from before the letters, covers every
  logger there that day. The loggers' own device names follow the same
  letters - a for the primary - as they are renamed; older names that do not
  are left as they are
* A ZL6 shared by a weather station and a soil moisture station gets one
  photo, under the weather station's name. The soil station's visit is the
  same visit, and its photo is that one
* Filed by the metadata manager at the end of a session that logged a visit,
  or later with "File station photos" - see `code/functions/photo_functions.R`



## Cross sections

`internal/discrete/surveys/gut_surveys/cross_sections/`, outside the metadata:
a cross section is a measurement of the channel, kept as data. It belongs to
the station, not to a logger - the channel stays when a logger is swapped -
and is the basis of a reach-averaged hydraulic radius where a station rests on
Manning rather than on flow measurements. Most stations never need one.

Each survey is two files with one stem, `<station>_cross_sections_<instrument>_<YYYYMMDD>`:
the instrument's export or the field record as it came, and beside it a CSV
of what was drawn from it, one row per point. Read with `read_cross_sections()`,
looked at with `browse_cross_sections()`. A TruPulse survey is brought in by
the metadata manager, Field Survey, "Cross sections - from a TruPulse export".

* `station_id`: The station
* `measured_on`: The survey's date, `YYYY-MM-DD`
* `date_is`: What `measured_on` means:

  * `exact`: the day it was measured
  * `on_or_before`: no later than that day, the day itself unknown

* `section`: The section's name within the survey - `1`, `2`, `3`, or
  `upstream`, `middle`, `lower`
* `point`: Order across the section, from the left bank
* `offset_m`: Distance across the channel from the instrument, in meters.
  Banks are named looking downstream; the left bank is negative
* `height_m`: Height above the section's thalweg - its lowest measured point -
  in meters. Each section has its own zero, so none needs tying to a sensor:
  the logger's height above the bed, in `surveys.csv`, says where the thalweg
  stands
* `point_type`:

  * `measured`: a point someone shot or read
  * `extended`: not measured - a bank carried up past the last shot, or a
    concrete channel's wall, giving a flood somewhere to go. Drawn as red
    crosses, and left out of `read_cross_sections()` unless asked for

* `method`: `level` (rod readings through a level), `laser` (TruPulse or
  other rangefinder) or `tape`
* `source`: The file the point was read from
* `notes`: Free text


## Flow measurements

`internal/discrete/hydro/flow_measurements.csv`, outside the metadata: discharge
measured by a person standing in the stream, at one moment - the counterpart
of the discharge series an instrument records on a schedule. One row per
measurement, whichever meter made it. Each FlowTracker2 measurement's own
files are kept whole beside it, in `flowtracker2/`, named
`<station>_<YYYYMMDD-HHMMSS>` - the FlowTracker's timestamp, the moment the
measurement ended. Recorded by the metadata manager, Field measurements and
surveys, "Flow measurement - from a FlowTracker2 export"; read with
`read_flow_measurements()`.

A measurement's water level is not stored here: it is read from the logger's
own record at the measurement's time.

* `station_id`: The station
* `start`, `end`: Local time, `YYYY-MM-DD HH:MM:SS`
* `time_is`: What the times mean:

  * `exact`: start and end as the instrument recorded them
  * `logged`: one time, written in the field, in `start`
  * `within`: only a range is known - no earlier than `start`, no later than `end`

* `discharge_m3s`: Blank for an attempt that gave none
* `area_m2`, `width_m`, `mean_depth_m`, `mean_velocity_ms`: As the FlowTracker2 computed them
* `uncertainty_iso_pct`, `uncertainty_ive_pct`: The FlowTracker2's two estimates of the discharge's uncertainty, in percent. At very low flow the IVE estimate can exceed 100%
* `instrument`: `flowtracker2` (from late 2023), `geopacks` (a GeoPacks Advanced Flowmeter, 2022), or `unknown`. A measurement with no files of its own was written down at the time, the files not kept
* `source`: The FlowTracker2 set's name, or the file the row came from - `prototype_measured_discharge.csv`, the field log of 2022-2023, or `prototype_qfits.csv`, the prototype's rating-curve input, both kept beside the record
* `prototype_stage_m`: The prototype's level for the measurement, from `qfits.csv`, kept for comparison. For a measurement known only by a range of dates, the only level there is
* `notes`: Free text
