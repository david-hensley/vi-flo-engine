# The data on Hugging Face: two machines' data roots and a folder of bare
# repositories standing in for the datasets, each begun as Hugging Face begins
# one - a single commit of its own .gitattributes.

skip_if(Sys.which("git") == "", "git is not installed")

local_datasets <- function(env = parent.frame()) {
  base <- normalizePath(tempfile("viflo-hf-"), winslash = "/", mustWork = FALSE)
  dir.create(base)
  withr::defer(unlink(base, recursive = TRUE, force = TRUE), envir = env)
  g <- function(dir, ...) system2("git", c("-C", shQuote(dir), "-c", "user.name=t", "-c", "user.email=t@t", ...),
                                  stdout = FALSE, stderr = FALSE)
  for (d in DATA_REPOS$dataset) {
    bare <- file.path(base, d)
    system2("git", c("init", "--quiet", "--bare", "--initial-branch=main", shQuote(bare)))
    seed <- file.path(base, paste0(d, "-seed"))
    dir.create(seed)
    g(seed, "init", "--quiet", "--initial-branch=main")
    writeLines("*.parquet filter=lfs diff=lfs merge=lfs -text", file.path(seed, ".gitattributes"))
    g(seed, "add", "--all"); g(seed, "commit", "--quiet", "-m", shQuote("initial commit"))
    g(seed, "push", "--quiet", shQuote(bare), "main")
  }
  withr::local_options(viflo.hf_datasets_url = paste0(base, "/"), viflo.data_lfs = FALSE,
                       .local_envir = env)
  base
}

two_roots <- function(env = parent.frame()) {
  b <- local_test_root(env = env)
  a <- local_test_root(env = env)
  list(a = a, b = b, use = function(r) Sys.setenv(VI_FLO_DATA_ROOT = r))
}

put <- function(rel, text = rel) {
  p <- file.path(Sys.getenv("VI_FLO_DATA_ROOT"), rel)
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeLines(text, p)
}
remote_files <- function(key) data_remote_files(key)


test_that("the first machine's files become the dataset's first commit; a dry run changes nothing", {
  local_datasets(); r <- two_roots(); r$use(r$a)
  put("internal/discrete/surveys/gut_surveys/slope/a.csv")
  capture.output(expect_equal(data_adopt("discrete"), "dry_run"))
  expect_false(metadata_in_git(data_repo_dir("discrete")))

  capture.output(expect_equal(data_adopt("discrete", dry_run = FALSE), "first"))
  expect_true("surveys/gut_surveys/slope/a.csv" %in% remote_files("discrete"))
  expect_true(file.exists(file.path(data_repo_dir("discrete"), ".gitignore")))
  expect_equal(DATA_GITATTRIBUTES[1], "* filter=lfs diff=lfs merge=lfs -text")
})

test_that("the second machine joins without deleting or overwriting anything", {
  local_datasets(); r <- two_roots()
  r$use(r$a); put("photos/station_photos/sr1_hydro_2026-11-25.jpg")
  capture.output(data_adopt("photos", dry_run = FALSE))
  r$use(r$b); put("photos/station_photos/fb2_hydro_2026-12-01.jpg")   # only the desktop has it
  capture.output(expect_equal(data_adopt("photos", dry_run = FALSE), "joined"))

  dir <- file.path(data_repo_dir("photos"), "station_photos")
  expect_setequal(list.files(dir), c("sr1_hydro_2026-11-25.jpg", "fb2_hydro_2026-12-01.jpg"))
  expect_true("station_photos/fb2_hydro_2026-12-01.jpg" %in% remote_files("photos"))

  # And the laptop gets the desktop's photo on its next sync
  r$use(r$a); capture.output(data_sync("photos", "x"))
  expect_true(file.exists(file.path(data_repo_dir("photos"), "station_photos", "fb2_hydro_2026-12-01.jpg")))
})

test_that("joining stops on a file the two machines hold differently", {
  local_datasets(); r <- two_roots()
  r$use(r$a); put("internal/discrete/hydro/flow_measurements.csv", "laptop")
  capture.output(data_adopt("discrete", dry_run = FALSE))
  r$use(r$b); put("internal/discrete/hydro/flow_measurements.csv", "desktop")
  capture.output(expect_equal(data_adopt("discrete", dry_run = FALSE), "stopped"))
  expect_equal(readLines(file.path(data_repo_dir("discrete"), "hydro", "flow_measurements.csv")), "desktop")
  expect_false("desktop" %in% remote_files("discrete"))
})

test_that("a deletion on one machine reaches the other - what Box never could do", {
  local_datasets(); r <- two_roots()
  r$use(r$a); put("internal/device-data/zentra/z6-1/z6-1_x_raw.rds"); put("internal/device-data/zentra/z6-1/z6-1_y_raw.rds")
  capture.output(data_adopt("device-data", dry_run = FALSE))
  r$use(r$b); capture.output(data_adopt("device-data", dry_run = FALSE))
  r$use(r$a); file.remove(file.path(data_repo_dir("device-data"), "zentra/z6-1/z6-1_x_raw.rds"))
  capture.output(data_sync("device-data", "Removed a duplicate"))
  r$use(r$b); capture.output(data_sync("device-data", "x"))
  expect_false(file.exists(file.path(data_repo_dir("device-data"), "zentra/z6-1/z6-1_x_raw.rds")))
  expect_true(file.exists(file.path(data_repo_dir("device-data"), "zentra/z6-1/z6-1_y_raw.rds")))
})

test_that("only the job publishes products; a build by hand stays, and can be discarded", {
  local_datasets(); r <- two_roots()
  r$use(r$a); put("internal/products/p2/manifest.csv", "v1")
  capture.output(data_adopt("products", dry_run = FALSE))
  r$use(r$b); capture.output(data_adopt("products", dry_run = FALSE))

  # The job, on the desktop, publishes
  withr::with_options(list(viflo.publish_products = TRUE), {
    put("internal/products/p2/manifest.csv", "v2")
    capture.output(data_sync("products", "Product 2 built by v2.11.0"))
  })
  # The laptop has a build of its own: kept, not overwritten
  r$use(r$a); put("internal/products/p2/manifest.csv", "laptop build")
  out <- capture.output(s <- data_sync("products", "x"))
  expect_equal(s$status, "kept")
  expect_equal(readLines(file.path(data_repo_dir("products"), "p2", "manifest.csv")), "laptop build")
  expect_match(paste(out, collapse = " "), "reset_products")

  capture.output(reset_products())
  expect_equal(readLines(file.path(data_repo_dir("products"), "p2", "manifest.csv")), "v2")
})

test_that("Product 1 is read in either layout, never from backfill or the shuttle readouts", {
  local_test_root()
  put("internal/device-data/zentra/z6-1_20260101_20260102_20260102T000000_raw.rds")
  put("internal/device-data/zentra/z6-2/z6-2_20260101_20260102_20260102T000000_raw.rds")
  put("internal/device-data/zentra/backfill/parsed/z6-3_20260101_20260102_20260102T000000_raw.rds")
  put("internal/device-data/hobo/21352826/21352826_20260101_20260102_raw.rds")
  put("internal/device-data/hobo/shuttle_readouts/21352826_20260101_20260102_raw.rds")
  expect_setequal(list_device_files(full.names = FALSE),
                  c("z6-1_20260101_20260102_20260102T000000_raw.rds",
                    "z6-2_20260101_20260102_20260102T000000_raw.rds",
                    "21352826_20260101_20260102_raw.rds"))
  expect_equal(nrow(list_raw_files(device_serial = "z6-2")), 1)
  expect_match(device_data_dir("z6-2"), "device-data/zentra/z6-2$")
})

test_that("Box is never given a .git folder, and the job no longer touches Box", {
  expect_true(".git/**" %in% DATA_BOX_EXCLUDES)
  job <- readLines(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "code", "jobs", "download_job.R"))
  expect_false(any(grepl("box_transfer|BOX_DATA_PATH|rclone", sub("#.*$", "", job))))
})


#### The move into device folders - delete with tools/migrations/device_folders_v2.11.R ####

source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools/migrations/device_folders_v2.11.R"))

test_that("each Product 1 file moves into its device's folder, the log and the record with it", {
  skip_if(!nzchar(Sys.which("rclone")), "rclone is not installed")
  local_test_root()
  log <- read_table("download_log")
  for (f in log$filepath) put(f)
  moves <- withr::local_tempfile(fileext = ".csv")

  capture.output(move_device_files(moves_path = moves, check_release = FALSE))
  expect_true(all(file.exists(file.path(Sys.getenv("VI_FLO_DATA_ROOT"), log$filepath))))

  capture.output(move_device_files(dry_run = FALSE, moves_path = moves, check_release = FALSE))
  after <- read_table("download_log")$filepath
  expect_true(all(grepl("/(zentra|hobo)/[^/]+/[^/]+$", after)))
  expect_true(all(file.exists(file.path(Sys.getenv("VI_FLO_DATA_ROOT"), after))))
  m <- read_moved_files(moves)
  expect_setequal(m$old_path, log$filepath)
  expect_setequal(m$new_path, after)
  expect_match(paste(capture.output(move_device_files(moves_path = moves, check_release = FALSE)),
                     collapse = " "), "Nothing to do")
})

test_that("on opening, nothing to do is said once", {
  local_datasets(); r <- two_roots(); r$use(r$a)
  put("internal/products/p2/manifest.csv", "v1"); put("photos/station_photos/a.jpg")
  capture.output(data_adopt("products", dry_run = FALSE)); capture.output(data_adopt("photos", dry_run = FALSE))
  withr::local_envvar(VI_FLO_HF_TOKEN = "test")
  out <- capture.output(data_sync_on_opening())
  expect_true("  Data: up to date" %in% out)
})

test_that("VI-FLO Tools' sync script reports in one line it can read", {
  root <- local_test_root()
  rscript <- file.path(R.home("bin"), "Rscript")
  # The test root is this session's VI_FLO_DATA_ROOT, which the script inherits
  out <- system2(rscript, shQuote(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "tools", "sync_data.R")),
                 stdout = TRUE, stderr = TRUE)
  expect_equal(tail(out, 1), "SYNC: ok")                # nothing in git here: nothing to sync
})

test_that("the job sends the readings before the log that names them, and holds the rest back if it cannot", {
  job <- readLines(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "code", "jobs", "download_job.R"))
  code <- sub("#.*$", "", job)
  first_device <- grep('data_sync\\("device-data"', code)[1]
  meta_syncs <- grep("metadata_sync\\(", code)
  # The first after the readings is the job's; any before is the opening pull
  pull_end <- grep("#### 3. Download ####", job)
  expect_true(all(meta_syncs[meta_syncs > pull_end] > first_device))
  # Each send after the readings is guarded on them having gone
  for (i in meta_syncs[meta_syncs > pull_end]) {
    expect_true(any(grepl("readings_sent", code[(i - 3):i])))
  }
  products <- grep('data_sync\\("products"', code)
  expect_true(any(grepl("readings_sent", code[(products - 3):products])))
})

test_that("git asked for a Hugging Face login gets the token, and nothing else is asked", {
  skip_if(Sys.which("git") == "", "git is not installed")
  withr::local_envvar(VI_FLO_HF_TOKEN = "hf_testtoken123", GIT_TERMINAL_PROMPT = "0")
  ask <- function(host) {
    q <- withr::local_tempfile()
    writeLines(c("protocol=https", paste0("host=", host), ""), q)
    suppressWarnings(system2("git", c(data_git_auth(), "credential", "fill"),
                             stdin = q, stdout = TRUE, stderr = TRUE))
  }
  hf <- ask("huggingface.co")
  expect_true("password=hf_testtoken123" %in% hf)
  expect_true("username=vi-flo" %in% hf)
  # Kept to huggingface.co: the helper is set for that address alone
  expect_true(any(grepl("credential.https://huggingface.co.helper=", data_git_auth(), fixed = TRUE)))
  expect_false(any(grepl("^'?\"?credential\\.helper=.+", data_git_auth())))
  # The token is never on the command line
  expect_false(any(grepl("hf_testtoken123", data_git_auth("hf_testtoken123"), fixed = TRUE)))
})
