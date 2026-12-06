################################################################################
# prepare_runner.R - a data root on GitHub's runner, for the weekly job
#
# GitHub Actions starts the weekly job on an empty machine. This makes it a
# VI-FLO machine for the length of one run, as setup_win.exe and the joins did
# for the laptop and the desktop:
#
#   1. a data root at VI_FLO_DATA_ROOT, with its datamap
#   2. the metadata, cloned from its private repository on GitHub with
#      METADATA_TOKEN
#   3. the datasets the job reads and writes - device data and products -
#      cloned from Hugging Face with VI_FLO_HF_TOKEN
#
# Run by .github/workflows/weekly-job.yml, before the job itself. Stops at the
# first thing that fails, so the job never runs on half a data root.
################################################################################

engine <- Sys.getenv("VI_FLO_ENGINE_ROOT")
root   <- Sys.getenv("VI_FLO_DATA_ROOT")
if (!nzchar(engine) || !nzchar(root)) stop("VI_FLO_ENGINE_ROOT and VI_FLO_DATA_ROOT must be set")

#### 1. The data root and its datamap ####
dir.create(root, recursive = TRUE, showWarnings = FALSE)
dm <- read.csv(file.path(engine, "data", "default_datamap.csv"), stringsAsFactors = FALSE)
dm$absolute_path <- file.path(normalizePath(root), dm$path)
write.csv(dm, file.path(root, "datamap_engine.csv"), row.names = FALSE)
source(file.path(engine, "code", "functions", "setup_functions.R"))
load_all_functions(quiet = TRUE)
cat("Data root at ", root, "\n", sep = "")

#### 2. The metadata ####
token <- Sys.getenv("METADATA_TOKEN")
if (!nzchar(token)) stop("METADATA_TOKEN is not set")
meta <- metadata_repo()
dir.create(dirname(meta), recursive = TRUE, showWarnings = FALSE)
url <- sub("^https://", paste0("https://x-access-token:", token, "@"), METADATA_REPO_URL)
out <- suppressWarnings(system2("git", c("clone", "--quiet", shQuote(url), shQuote(meta)),
                                stdout = TRUE, stderr = TRUE))
if (!is.null(attr(out, "status"))) {
  stop("The metadata could not be cloned:\n  ", gsub(token, "<token>", paste(out, collapse = "\n  "), fixed = TRUE))
}
cat("Metadata cloned\n")

#### 3. The datasets the job uses ####
for (k in c("device-data", "products")) {
  dir <- data_repo_dir(k)
  unlink(dir, recursive = TRUE)
  dir.create(dirname(dir), recursive = TRUE, showWarnings = FALSE)
  r <- data_git(c("clone", "--quiet", shQuote(data_repo_url(k)), shQuote(dir)), dirname(dir), timeout = 3600)
  if (!r$ok) stop(data_repo_label(k), " could not be cloned:\n  ", paste(tail(r$out, 4), collapse = "\n  "))
  n <- length(list.files(dir, recursive = TRUE))
  cat(data_repo_label(k), " cloned - ", n, " files\n", sep = "")
}

# Every other folder the datamap names, empty, so nothing trips on its absence
for (p in dm$absolute_path) dir.create(p, recursive = TRUE, showWarnings = FALSE)
cat("Ready\n")
