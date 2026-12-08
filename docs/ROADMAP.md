# Roadmap

Open work, with where it came from and what it is waiting on.

This file exists because the list was living in session transcripts and in
recollection, which meant rediscovering it each time — and carrying at least
one item that had never existed. Anything genuinely finished is deleted rather
than struck through; `CHANGELOG.md` is the record of what was done.

Last reviewed: **2026-12-05**

---

## Versions ahead

Engine versions follow the product ladder: a major version is tagged when a
product runs unattended - v1 the metadata manager, v2 the data products, v3
Product 3 - and work toward the next goes out as minor releases meanwhile,
fixes as patches. Some of it must: a column change is tagged in the sitting
it is made. The dataset release that gets cited - a DOI, its own station
list - is numbered separately, on its own clock.

- **v2.11.0** - released 2026-12-05: the data on Hugging Face as
  four datasets, synced like the metadata, products published only by the
  weekly job, Product 1 in a folder per device; no more table backups; the
  rule for a migration that reshapes a table
- **v2.12.0** - released 2026-12-06: cleaning up after ourselves before
  v3. Nothing on it was dropped. **v2.12.1**,
  the same evening: the first run on GitHub Actions could not upload to
  Hugging Face, and sent its log without its readings
  1. An offline snapshot (see below) - built, the first made 5 December
     2026 - and then Box stops (see *What Box becomes*) - built
  2. The weekly job to GitHub Actions, after Box stops, so the products are
     built by neither machine (see *The job to GitHub Actions*) - built
  3. Coordinates on every Product 2 row (see *Where each reading was taken*
     below), and `pressure` renamed `air_pressure` - built - then one
     rebuild, the cloud job's first real run, looked over with
     `browse_product()`
  4. Subscription expiry from ZentraCloud (see below) - built
  5. The metadata manager's wishlist and review (see *Metadata manager*) -
     built
  6. The weekly email (see *Operations*) - built
  7. Whether the older rows use `removed` and `decommissioned` as now meant -
     checked, all as meant
  8. The *Smaller* items under *Engineering* - done
  9. Last, a review of the test suite and a bug review. Tests are added with
     every change and never taken away, so some now guard what no longer
     exists - a spent migration, a workflow since replaced, a check another
     test repeats. Each is named with why it may be obsolete, and kept or
     deleted by decision, not by default - done
- **v2.13.0** - released 2026-12-07 (v2.13.1, current, the next day: Product 2's fingerprints the same on Windows and Linux) - stations named the short way: any function taking stations
  takes a site (`SR1`), a site's letters (`sr`, every Salt River site), a
  type (`hydro`) or an island (`stx`, `stt`, `stj`), the same kind adding up
  and different kinds narrowing - `c("sr", "hydro")`, every Salt River hydro
  station. `browse_product()`, the cross sections, the flow measurements,
  `print_network_status()` and `print_network_todo()`; `read_product()` too,
  where the terms come to one station. Islands by coordinates: St. Croix
  below 18° N; St. Thomas north of it and west of 64.813982° W; St. John
  north and east. With it, a reminder in start.R and the to-do list
  when the weekly job has not run in a week, `run_weekly_job()`, and a
  second try at a push Hugging Face refuses for a missing upload. Alongside,
  needing no release: six overnight tries on Mondays, and a Cloudflare Worker
  that emails at 7:45 when the job is still outstanding and starts it on
  `run weekly`
- **v3** - Product 3 automatic and unattended: QC under declared parameters,
  gap filling by declared rules, and the first derived series, level, from
  Product 2 pressure and the barometric pairing table
- **After v3** - the computed variables beyond level (discharge, storage and
  the rest), and v4, Product 4: the workflow for human decisions. Discharge
  sits here, resting on rating curves that are partly experimental

Not scheduled until they are needed: the Emlid Reach RS4, HYPROP and PARIO.

**Where each reading was taken.** A station that moves keeps its name - fb1
is a site, and the network's history runs through it - but a reading taken
before a move and one taken after are from different places, and someone
downloading by location needs to tell them apart. *Built for v2.12*: every
Product 2 row carries `lat`, `lon` and `elev` from the deployment in place at
that moment,
missing rows included, so a gap never reads as a move. A move is then visible
in the data itself, with no second naming scheme to keep in step; a future
downloader can offer a multi-location station's locations to choose from by
reading them there. A Product 2 format change, so every file is rebuilt once,
in v2.12.

The same rebuild renames the variable `pressure` to `air_pressure`: the
barometer's reading, from an ATMOS 41 or a HOBOlink MX2001's own sensor, sat
beside the water-level loggers' `abs_pressure` under a name that told the two
apart only by habit. Three rows of `data/variables.csv`, the data dictionary,
and whatever reads the barometric series for level.

**Subscription expiry from ZentraCloud.** *Built for v2.12.* The to-do
list asks ZentraCloud for each current logger's subscription - `GET
/v5/devices?expand=subscription`, which zentraR does not ask for - and lists
an inactive one at once and one lapsing within 30 days that does not renew
by itself. The same call brings each logger's settings: a logging interval
that differs from the metadata's `interval_min`, and a change the logger has
yet to confirm, are listed under *Status to check*. ZentraCloud's location
is not compared: it differs slightly from the coordinates recorded in the
field, which are the reference.

**ZentraCloud keeps 914 days.** Measurements older than about two and a half
years cannot be fetched again: the archive here is the only copy of anything
earlier. One more reason for the offline snapshot below.

**An offline snapshot.** *Built for v2.12* - `make_snapshot("E:/")`, see the
README. Monthly, and at each release; each stamped with the release, holding
the data, the metadata's history and the engine's; checked file by file;
those over 24 months old removed. Once one exists, Box stops.

---

## The website and the people around it

Raised 7 December 2026; not scheduled - Product 3 comes first - but the
direction is set. vi-flo.org is a Cloudflare Pages site built from the
`vi-flo` repository, and Cloudflare's Workers, storage and spam check cover
everything below, mostly within its free limits. Roughly in order:

1. **A station map** - every station, colored by type, with what it measures,
   since when and when last heard from. The weekly job publishes a small
   public stations file for it, so it keeps itself current. To decide:
   exact coordinates, or rounded to about 100 m - a logger is easier to find
   than to replace
2. **Station pages** - recent charts for each station, from summary files the
   job publishes beside the stations file
3. **Flood photos from the public** - a form, not an email, so every photo
   comes with a time and a place: the photo's own timestamp and GPS where the
   phone kept them, a map pin otherwise, and neither optional; what it shows;
   and explicit permissions - to display it, to use it in research, how to
   credit it. Submissions go to private storage and an email to David, who
   approves, rejects or keeps one for research only; approved photos may
   later show on the map, their hidden location data stripped. Ground truth
   against the hydro stations for the same hour, and a first step toward more
   citizen science
4. **Contributions to the catalog** - *vi-flo-catalog's*: a Contribute tab
   where someone offers a document, a link or a dataset, or only describes
   what they have, each becoming a row in the catalog's intake list to follow
   up from. The same machinery as the photo form
5. **contact@vi-flo.org**, with a friendly automatic reply
6. **Public data download** - with the dataset release (below), which
   settles what is public, under what license, and how it is cited

### Reports written automatically

The weekly job computes the facts in R - rainfall totals, peaks and when,
how soil moisture answered, comparisons with earlier years, gaps and faults -
and sends them, with standing notes on each station, to Claude through
Anthropic's API, which writes the interpretive paragraphs. Only from the
numbers it is given: a station with faults gets plain wording, not a reading
of a dead sensor as a drought.

**Network-wide first**: a short "this week across the network" paragraph in
the weekly email, reviewed every Monday by the person reading it, before any
report reaches the website. Station-by-station reports only once that has
earned trust, and drafts to David for approval before anything publishes on
its own. A paid API key of its own, a GitHub secret like the rest; check
Anthropic's terms on how API data is handled before sending network data.

---

## Dataset release

The dataset that gets cited is released separately from the engine, and
numbered on its own clock: a release is a fixed set of stations and dates,
not whatever the engine holds that week.

- A Zenodo DOI (or similar) for each release, its metadata pointing to
  vi-flo.org with instructions for citing it, so the citations gather in one
  place
- The data hosted on vi-flo.org through Hugging Face, once the archive is
  there (see *Where the archive lives*)
- A data paper as the standing citation for the network and its software

Not yet scheduled. The move to Hugging Face it waited on is done.

---

## Field work

What needs a visit - loggers not reporting, low batteries, memory filling,
surveys outstanding, known broken boxes - is on the to-do list
(`print_network_todo()`), worked out from the metadata each time rather than
written down here, where it would go stale.

### Turning points, if a reach ever needs them

The rod workflow assumes one instrument setup sees both rebars. A reach too
long or too bendy for that needs turning points, which breaks the pair
structure. Not built, deliberately: until such a reach exists, the fall is
measured some other way and typed in meters, with a note saying how. Build it
only when a real survey needs it.

---

## Ponds

Windsor (`srl1_pond`) and Hermitage (`bt1_pond`) were registered on 17
October 2026: U20-001-01 loggers, launched 13 May at 15 minutes, which fill
their memory around **Christmas Eve**. Their surveys are on the to-do list.
The HOBO import and Product 2 take a pond logger as they take a gauge's -
checked in November 2026, every place the code treats `hydro` apart, and
tested end to end.

- **Barometric pairing.** Both ponds are on St Croix, so in the STX zone. They
  need declared sources like any gauge, and the pairing table has only ever
  held hydro stations
- **Stage to volume.** A water level becomes stored volume through a
  stage-volume curve from the bathymetry - a parameter set, as a rating curve
  is for discharge. Product 2 and beyond; the bathymetry is still being
  collected
- **Surface temperature loggers.** Many and short-lived, so not stations:
  their readings go to Product 0 and 1 like any logger's, and their positions,
  depths and in-water times to a campaign record beside `device_metadata.csv`,
  attributed through it at Product 2. Designed when the ponds hold water


### Role is time-varying, and metadata cannot say so

`device_role` records what a logger is now. Fish Bay's pair inverted in
February 2024 — the upstream logger came out and went back in downstream — so
for 2021 to 2023 both rows read `secondary` with no primary. SR1's HOBOlink
was primary until Backup went in, then secondary, with no new row.

Less pressing since October 2026: Product 2 keys a level logger's series by
deployment, not role, so roles only matter to whatever later combines
deployments into a station's level or discharge - and that work is still
experimental. A role history file was built and withdrawn the same day. If a
derived product needs past roles, the maintenance log and the dossiers hold
them. Barometric pairing has the same shape.

Survey geometry no longer has this problem: since v2.9 every survey is its
own dated row in `surveys.csv`, and nothing overwrites an earlier one.

### Barometric pairing

The scheme is designed and written up in the README: a declared pairing per
station, with validity periods and a priority order, so a fallback when a
weather station dies is deterministic rather than runtime cleverness.

What does not exist is the file itself, or a prompt in the metadata manager
asking for a pairing when a station is established. That prompt should offer
the nearest weather station, and warn when it is more than 2 km away. `site.correspondence.csv`
in the prototype archive recorded this; nothing in VI-FLO does yet.

### `decommissioned` and `removed` overlap in practice

Both describe a station or device that has stopped. Since v2.9 each status's
meaning is written once, in the data layer, and shown wherever a status is
chosen — `removed` is the logger taken out with the station continuing,
`decommissioned` the station itself shut down. Whether the older rows follow
those meanings has not been checked.

---

## Where the archive lives

Sketched on 7 October. Three things move; two have.

### Three things move

**Metadata to a git repository.** Small CSVs, slow-changing, every change
meaningful. Git gives history, conflict detection instead of silent
overwrites, and a place a runner can both read and write. *Done in v2.10* -
`vi-flo-engine-metadata`; how a change to a table's columns lands is in
`tools/migrations/README.md`.

**The data to Hugging Face.** *Done in v2.11*, as four private datasets of
the VI-FLO organization - device data, discrete data, products and photos -
each a git clone of its folder on every machine, so moves and deletions
travel too. Products are published only by the weekly job. `device-data/`
kept its name: `archive/` was weighed and judged too vague.

**The scheduled job to GitHub Actions.** *Done in v2.12* - see below.

### What Box becomes

Box stopped in v2.12, once the offline snapshot existed - so there was never
one safety net fewer than before. Nothing copies to or from it: not the job,
not start.R or the launcher, not VI-FLO Tools. It stays as a frozen copy of
the data as it stood that day, and `box_check()` compares a machine with it
by hand. Its code is removed during v3, once Hugging Face has run under
Product 3's rebuilds.

### The job to GitHub Actions

*Built for v2.12*: the weekly job runs on GitHub's servers every Monday, and
from the Actions page's **Run workflow** button, so the products on Hugging
Face are built by neither machine, and a power cut or a machine left off no
longer costs a Monday. `.github/workflows/weekly-job.yml` makes the runner a
VI-FLO machine for one run - R, the packages, a data root with the metadata
and the device data and products cloned fresh - and runs the job as a
machine does. The repository is public, so its minutes cost nothing; the
whole log stays on the Actions page for 90 days, its end in the weekly email.
To watch: how long a run takes, against the three-hour limit, and whether
cloning the device data each week is worth caching. HOBO offloads, metadata
work and snapshots stay on the machines, and `run_download.bat` stays as the
job by hand.

### Still to decide

**Squashing the products dataset's history** when its
rebuilds near the 100 GB private allowance: the machines' clones follow it on
their next pull.

### The query tool is the seed of this

A function taking station, variable and period and returning the data is the
same function a web request calls. Written as a pure function with a thin
wrapper, it moves to a Cloudflare Worker unchanged — which is what makes
`.csv.gz` the right storage format, since nobody has to open one by hand.

---

## Product 2

### HOBOlink level is recomputed, not carried

A HOBOlink export holds the station's own computed water level alongside the
raw pressures. VI-FLO recomputes level from pressure so every station derives
the same way. Product 2 carries HOBOlink's own as `hobolink_level`, a check;
the derived `level` waits on the barometric pairing table.

---

## Product 3, undesigned

Level to flow. Gauge zero flow. Flow measurement ingest. Rating curves as
time-varying calibrations. Water level as a terminal product in its own right.
QC decisions stored separately from the data they describe. Publish as
distinct from backup.


### Port records to check against the data

Two stations whose port records are in doubt, to be settled from the readings
themselves:

- **UVI, port 2.** Its TEROS 10 at 10 cm is closed in `zentra_ports.csv` on
  16 February 2024, but its last real reading in the data is 10 November
  2024 - so its readings between are unattributed if the earlier date is
  wrong, or rightly left out if they are not to be trusted.
- **Fish Bay 2's soil station.** When its logger was replaced in October
  2026 the cables may have gone into different ports than recorded, so which
  port is which depth is uncertain. A local station: its readings come in at
  the next visit, not before spring 2027, and the depths may be told apart
  from how each responds to rain.

### Surveys that change over time

A channel moves: sediment slowly buries a logger, a flood scours the bed. So a
station's surveys - sensor heights above the bed, a reach's fall, its cross
sections, and the flow measurements a rating curve rests on - each hold for a
time, not for good. Product 3's levels, and later its rating curves and
flows, are to take the survey in force at each reading's date, perhaps
easing from one survey to the next where the change was gradual. `surveys.csv`
already keeps every survey with its date. The reminder to resurvey is
v2.12's (see *Smaller*).

### QA reads the maintenance log

A `maintenance` entry naming a known fault bounds a window that Product 3
should flag — the maintenance log is the only place in metadata that can do
that. The six-month rule belongs here too: a station unvisited for more than
six months is suspect, because a clean correction record can mean a
well-behaved station or an unwatched one.

---

## Metadata manager

The wishlist from September, settled in v2.12:

- **A note on a port** - *built*: `zentra_ports.csv`'s `note`, for whatever
  a sensor and depth do not say, added in *Review a station's record*.
- **Sensor serials** - *built*: `sensor_serial`, from what ZentraCloud
  reports, and a to-do line when it reports a different one.
- **Establishing an already-decommissioned station** - *dropped*. Turpentine
  Run 2 needed it, entered by migration in October 2026; no station like it
  is left to reconstruct, and a migration can still do it if one appears.

### The review

*Built for v2.12*, as a one-off rather than a monthly walk through every
station: the to-do list asks once a station's record is three months old -
twice as often as the field visits - and the metadata manager's *Review a
station's record* answers it for that station, showing its current rows and
stamping `last_reviewed_utc`, with no field visit invented.

---

## Operations

### The weekly email

*Built for v2.12*, in place of a reminder before a logger's memory fills:
every run of the weekly job sends the whole to-do list, or the error when it
fails, from engine@vi-flo.org through Cloudflare. Sent every time, its
absence says the job did not run.

### The to-do list keeps growing

Each line lands where its kind of work is:

- **An ATMOS 41 more than 3° from level** - *built for v2.12*, on either
  axis, or the combined angle a G2 reports, from the latest reading in its
  logger's newest Product 1 file. The tilt's history stays out of Product 2
  until Product 3 has a use for it.
- **A sensor ZentraCloud reports at fault** - *built for v2.12*: a sensor
  whose latest reading carries an error code, in METER's words.
- **Product 3's data-quality findings** - a sensor whose readings look wrong,
  as a check on that sensor's integrity. Part of v3.

---

## Engineering

### Multi-user

Shelved on 1 October — *"not forget it, but its not top of list anymore."*

The read-only flag, `last_modified` and `last_modified_by`, force pull before
write and push after, savepoint before pulling, Box versioning, row IDs and
origin on both logs.

Underneath it is a real question: a folder of CSVs has nothing arbitrating
concurrent writes, and whoever saves last wins. The answer is either a database
or a convention strict enough to stand in for one. It becomes urgent the day a
second person writes metadata.

### maint-logger to the GUI

Raised three times in September, parked each time.

### Smaller

- **A resurvey reminder** - *built for v2.12*: the to-do list asks for a
  gut or pond station to be surveyed again once its last survey is a year
  old - a channel silts up and scours, and a sensor's height above the bed, a
  reach's fall and its cross section drift with it. How processing uses
  surveys that change over time is Product 3's (see there)
- **Zentra cable offloads** - *settled in v2.12*: a ZL6's data reaches
  VI-FLO through ZentraCloud only, a cable download uploaded from ZENTRA
  Utility like a phone's; the placeholder export instructions are gone. If
  the first upload proves impossible, the visit stays unfinished on the to-do
  and its workbook is the file a reader would be built from
- A field-notes transcription helper - *dropped*

---

## Field and QA

### Old sensor heights

When recording sensor heights, read `docs/backfill/LEVEL_CORRECTIONS.md`
first: the prototype's level offsets at SR1, SR2, Fish Bay and Dorothea, and
the only old sensor heights on record.

### The flat 10 cm sensor at `sr1_vwc2`

`z6-38174`'s shallowest sensor has produced sixteen distinct values across
3,246 readings and did not move when 30 mm of rain fell on 6-7 October 2026.
Its counterpart at Salt River 2, the same depth and the same storm, rose
0.106.

A contact problem, a cable fault, or genuinely dry hydrophobic soil shedding
water past the sensor. Needs a visit.

### Drought and hydrophobicity

Whether dry soil at several sites is shedding water past the sensors rather
than wetting. Bears on how soil moisture is interpreted across the drought.
