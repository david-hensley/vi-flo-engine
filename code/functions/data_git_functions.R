################################################################################
#                         THE DATA ON HUGGING FACE                             #
#                                                                              #
# Four folders of the data root are git repositories, each a dataset of the    #
# VI-FLO organization on Hugging Face:                                         #
#                                                                              #
#   internal/device-data   vi-flo-engine-device-data   Products 0 and 1        #
#   internal/discrete      vi-flo-engine-discrete      surveys, flow, sections #
#   internal/products      vi-flo-engine-products      Product 2, and on       #
#   photos                 vi-flo-engine-photos        station photos          #
#                                                                              #
# Git carries them between machines as it carries the metadata: a pull brings #
# the other machine's new files, and its moves and deletions too, which Box    #
# never could. They sync at the same moments - on opening, on quitting the     #
# metadata manager, in the weekly job - through the same metadata_sync(),      #
# with git run by data_git() rather than meta_git().                          #
#                                                                              #
# Products are the exception. Only the weekly job publishes them, built by a   #
# tagged release: a build by hand is an experiment, and stays on the machine  #
# that made it. On opening, a machine with builds of its own keeps them and   #
# says so; reset_products() takes Hugging Face's instead.                     #
#                                                                              #
# The token is VI_FLO_HF_TOKEN, from api_tokens.csv. Git is given it on each  #
# call, as a password, and for huggingface.co alone: the files themselves go  #
# to Hugging Face's storage at addresses carrying their own permission, which #
# refuses an upload that also brings ours. Windows' sign-in window is kept    #
# shut, so a refused token is a message, never a prompt nobody is there to    #
# answer.                                                                      #
#                                                                              #
# Every file is a large file - git-xet or git-lfs stores it - but git's own   #
# two. Only a folder holding .git is touched: a sandbox or a test root copies #
# no .git, so nothing it does can reach Hugging Face.                         #
################################################################################


# The datasets, by the folder each is: a named path, or its parent
DATA_REPOS <- data.frame(
  key     = c("device-data", "discrete", "products", "photos"),
  dataset = c("vi-flo-engine-device-data", "vi-flo-engine-discrete",
              "vi-flo-engine-products", "vi-flo-engine-photos"),
  label   = c("Device data", "Discrete data", "Products", "Photos"),
  stringsAsFactors = FALSE
)

# Where the datasets are. Tests point it at a folder of bare repositories
HF_DATASETS_URL <- "https://huggingface.co/datasets/VI-FLO/"

DATA_GITATTRIBUTES <- c(
  "* filter=lfs diff=lfs merge=lfs -text",
  ".gitattributes !filter !diff !merge text",
  ".gitignore !filter !diff !merge text"
)

# Clutter, and an export not yet archived - the HOBO CSV lands at the top of
# hobo/ until the ingest files it and deletes it
DATA_GITIGNORE <- c(
  "*.partial", "Thumbs.db", ".DS_Store", "desktop.ini", "~$*", ".Rhistory", ".RData",
  "/hobo/*.csv", "/zentra/*.csv"
)


#' A dataset's folder on this machine
#'
#' @param key Character. "device-data", "discrete", "products" or "photos"
#' @return Character
data_repo_dir <- function(key) {
  switch(key,
         "device-data" = dirname(wds("device_zentra")),
         "discrete"    = wds("discrete"),
         "products"    = wds("products"),
         "photos"      = dirname(wds("station_photos")),
         stop("Not a dataset: ", key, call. = FALSE))
}


#' A dataset's address
data_repo_url <- function(key) {
  paste0(getOption("viflo.hf_datasets_url", HF_DATASETS_URL),
         DATA_REPOS$dataset[DATA_REPOS$key == key])
}


#' The label a dataset's lines begin with
data_repo_label <- function(key) DATA_REPOS$label[DATA_REPOS$key == key]


# A credential helper that answers git with the token from the environment:
# nothing on disk, and the token never on a command line
DATA_GIT_CREDENTIAL_HELPER <- "!f() { echo username=vi-flo; echo password=$VI_FLO_HF_TOKEN; }; f"

#' How git signs in to Hugging Face, as -c arguments
#'
#' Two ways at once, because git and git-xet ask differently. git and git-lfs
#' send the header. git-xet, which uploads the files, asks git for a login
#' with `git credential fill` - and finds none on a machine with no stored
#' login, such as GitHub's runner, where every upload failed with "could not
#' read Username". So a credential helper for huggingface.co alone answers it
#' from VI_FLO_HF_TOKEN. Any other helper is set aside first, so a login
#' stored on the machine is never used or changed.
#'
#' @param token Character. VI_FLO_HF_TOKEN
#' @return Character vector of arguments for git
data_git_auth <- function(token = Sys.getenv("VI_FLO_HF_TOKEN")) {
  auth <- c("-c", "credential.helper=")
  if (!nzchar(token)) return(auth)
  basic <- jsonlite::base64_enc(charToRaw(paste0("vi-flo:", token)))
  c(auth,
    "-c", shQuote(paste0("credential.https://huggingface.co.helper=", DATA_GIT_CREDENTIAL_HELPER)),
    "-c", shQuote(paste0("http.https://huggingface.co/.extraHeader=", "Authorization: Basic ", basic)))
}

#' Runs git in a dataset's folder, signed in to Hugging Face
#'
#' As meta_git(), with the token: given as a password, for huggingface.co
#' alone, and never written into the repository's settings - see
#' data_git_auth(). The sign-in window is shut, so a refusal comes back as
#' text.
#'
#' @param args Character vector of arguments
#' @param repo Character. The folder
#' @param timeout Numeric. Seconds
#' @return List: ok, out - the token masked
data_git <- function(args, repo, timeout = 600) {
  token <- Sys.getenv("VI_FLO_HF_TOKEN")
  auth <- data_git_auth(token)
  basic <- if (nzchar(token)) jsonlite::base64_enc(charToRaw(paste0("vi-flo:", token))) else NULL
  old <- Sys.getenv(c("GIT_TERMINAL_PROMPT", "GCM_INTERACTIVE"), unset = NA)
  Sys.setenv(GIT_TERMINAL_PROMPT = "0", GCM_INTERACTIVE = "never")
  on.exit({
    for (v in names(old)) if (is.na(old[[v]])) Sys.unsetenv(v) else do.call(Sys.setenv, as.list(old[v]))
  }, add = TRUE)

  out <- tryCatch(
    suppressWarnings(system2("git", c("-C", shQuote(repo), auth, meta_git_identity(repo),
                                      "-c", "core.quotepath=off", args),
                             stdout = TRUE, stderr = TRUE, timeout = timeout)),
    error = function(e) structure(conditionMessage(e), status = 127L))
  status <- attr(out, "status")
  out <- as.character(out)
  if (nzchar(token)) out <- gsub(token, "<token>", out, fixed = TRUE)
  if (!is.null(basic)) out <- gsub(basic, "<token>", out, fixed = TRUE)
  list(ok = is.null(status) || identical(as.integer(status), 0L), out = out)
}


#' Commits, pulls and pushes one dataset
#'
#' metadata_sync(), for a dataset. Products only when publishing - see
#' products_pull() for every other machine and moment.
#'
#' @param key Character
#' @param message Character. Commit message
#' @param quiet Logical
#' @return Invisibly, as metadata_sync()
data_sync <- function(key, message, quiet = FALSE) {
  repo <- tryCatch(data_repo_dir(key), error = function(e) NULL)
  if (is.null(repo) || !metadata_in_git(repo)) {
    return(invisible(list(status = "not_in_git")))
  }
  if (key == "products" && !isTRUE(getOption("viflo.publish_products"))) {
    return(products_pull(quiet = quiet))
  }
  ensure_data_gitignore(repo)
  metadata_sync(message, repo, quiet = quiet, git = data_git,
                label = data_repo_label(key), host = "Hugging Face",
                push_timeout = 7200, attributes = NULL)
}


#' A dataset's ignore list, with every line DATA_GITIGNORE now has
#'
#' Written whole only when a dataset is first made; lines added since -
#' .Rhistory and .RData in v2.13 - are added here, and go with the sync.
#'
#' @param repo Character. The dataset's folder
#' @return Invisibly, the lines added
ensure_data_gitignore <- function(repo) {
  f <- file.path(repo, ".gitignore")
  have <- if (file.exists(f)) readLines(f, warn = FALSE) else character(0)
  add <- setdiff(DATA_GITIGNORE, trimws(have))
  if (length(add)) {
    writeBin(charToRaw(paste0(paste(c(have[nzchar(trimws(have))], add), collapse = "\n"), "\n")), f)
  }
  invisible(add)
}


#' Syncs every dataset this machine has in git
#'
#' @param message Character
#' @param keys Character. Which
#' @param quiet Logical
#' @return Invisibly, a named list of each result
data_sync_all <- function(message, keys = DATA_REPOS$key, quiet = TRUE) {
  out <- lapply(keys, function(k) tryCatch(data_sync(k, message, quiet = quiet),
                                           error = function(e) {
                                             cat("  ! ", data_repo_label(k), ": ", conditionMessage(e), "\n", sep = "")
                                             list(status = "failed")
                                           }))
  invisible(setNames(out, keys))
}


#' Takes the products Hugging Face has, unless this machine built its own
#'
#' Products come only from the weekly job, so this machine never has commits
#' of its own to send - only, at most, builds by hand it has not thrown away.
#' Those are kept, and said; anything else is replaced by what was published,
#' which also follows a history Hugging Face has had squashed.
#'
#' @param quiet Logical
#' @return Invisibly, a list: status, kept
products_pull <- function(quiet = FALSE) {
  repo <- data_repo_dir("products")
  say <- function(...) cat("  Products: ", ..., "\n", sep = "")
  fetched <- data_git(c("fetch", "--quiet", "origin"), repo, timeout = 600)
  if (!fetched$ok) {
    say("Hugging Face could not be reached - working on this machine's copy")
    return(invisible(list(status = "offline", committed = character(0), pulled = 0L, pushed = 0L)))
  }
  kept <- metadata_changed_files(repo, data_git)
  if (length(kept) > 0) {
    say(length(kept), " file", if (length(kept) != 1) "s", " built here kept - not updated ",
        "from Hugging Face. reset_products() takes what the job published")
    return(invisible(list(status = "kept", kept = kept, committed = character(0), pulled = 0L, pushed = 0L)))
  }
  same <- identical(data_git(c("rev-parse", "HEAD"), repo)$out,
                    data_git(c("rev-parse", "origin/main"), repo)$out)
  if (!same) {
    r <- data_git(c("reset", "--quiet", "--hard", "origin/main"), repo, timeout = 3600)
    if (!r$ok) {
      say("could not update - ", paste(tail(r$out, 2), collapse = " "))
      return(invisible(list(status = "failed", committed = character(0), pulled = 0L, pushed = 0L)))
    }
    say("updated to what the job published")
  } else if (!quiet) {
    say("up to date")
  }
  invisible(list(status = "ok", kept = character(0), committed = character(0),
                 pulled = if (same) 0L else 1L, pushed = 0L))
}


#' Throws away products built here, for what the job published
#'
#' @return Invisibly, TRUE when done
reset_products <- function() {
  repo <- data_repo_dir("products")
  if (!metadata_in_git(repo)) stop("This machine's products are not in git yet", call. = FALSE)
  kept <- metadata_changed_files(repo, data_git)
  if (!data_git(c("fetch", "--quiet", "origin"), repo)$ok) {
    stop("Hugging Face could not be reached", call. = FALSE)
  }
  data_git(c("reset", "--quiet", "--hard", "origin/main"), repo, timeout = 3600)
  data_git(c("clean", "-fdq"), repo)
  cat("✓ Products as the job published them - ", length(kept), " file",
      if (length(kept) != 1) "s", " built here discarded\n", sep = "")
  invisible(TRUE)
}


#' The sync on opening: what is uncommitted committed, the other's pulled
#'
#' @return Invisibly, the results
data_sync_on_opening <- function() {
  keys <- DATA_REPOS$key[vapply(DATA_REPOS$key, function(k)
    isTRUE(tryCatch(metadata_in_git(data_repo_dir(k)), error = function(e) FALSE)), logical(1))]
  if (length(keys) == 0) return(invisible(NULL))
  if (!nzchar(Sys.getenv("VI_FLO_HF_TOKEN"))) {
    cat("  ! Data: VI_FLO_HF_TOKEN is not set - run tools/set_api_tokens.py\n\n")
    return(invisible(NULL))
  }
  cat("  Syncing the data with Hugging Face...\n")
  flush.console()
  res <- data_sync_all(paste0("Changes found uncommitted when ", Sys.info()[["nodename"]],
                              " opened a session"), keys, quiet = TRUE)
  # Each says what it did; only when none did anything is it said once here
  quiet_one <- function(r) identical(r$status, "ok") && length(r$committed) == 0 &&
    isTRUE(r$pulled %in% 0L) && isTRUE(r$pushed %in% 0L)
  if (all(vapply(res, quiet_one, logical(1)))) {
    cat("  Data: up to date\n")
  }
  cat("\n")
  invisible(res)
}


#' The state of each dataset, for start.R
#'
#' @param fetch Logical
#' @return Named list of git_state() results with in_git
data_git_state <- function(fetch = TRUE) {
  setNames(lapply(DATA_REPOS$key, function(k) {
    repo <- tryCatch(data_repo_dir(k), error = function(e) NULL)
    if (is.null(repo) || !metadata_in_git(repo)) return(list(in_git = FALSE))
    # Fetched with the token; git_state() then only reads
    reached <- fetch && data_git(c("fetch", "--quiet", "origin"), repo, timeout = 60)$ok
    st <- git_state(repo, fetch = FALSE)
    st$fetched <- reached
    c(list(in_git = TRUE), st)
  }), DATA_REPOS$key)
}


#' What Box must never carry: git's own folders
#'
#' Box no longer carries the data since v2.12, but box_check() still compares
#' a machine with it, and leaves out .git - a repository's inner workings, which on Box
#' would reach the other machine as a broken copy.
DATA_BOX_EXCLUDES <- ".git/**"


#' The files a dataset's folder holds that would go into git
#'
#' @param repo Character
#' @return Character, relative paths
data_files_for_git <- function(repo) {
  f <- list.files(repo, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  f <- f[!startsWith(f, ".git/")]
  clutter <- grepl("(^|/)(Thumbs\\.db|\\.DS_Store|desktop\\.ini)$", f) | grepl("(^|/)~\\$", f) |
    grepl("\\.partial$", f) | grepl("^(hobo|zentra)/[^/]+\\.csv$", f)
  f[!clutter]
}


#' The files a dataset already holds on Hugging Face
#'
#' Read from a shallow copy in a temporary folder: names only, never the
#' files themselves.
#'
#' @param key Character
#' @return Character, or stops when Hugging Face cannot be read
data_remote_files <- function(key) {
  tmp <- tempfile("viflo-remote-")
  dir.create(tmp)
  on.exit(unlink(tmp, recursive = TRUE, force = TRUE), add = TRUE)
  data_git(c("init", "--quiet"), tmp)
  r <- data_git(c("fetch", "--quiet", "--depth", "1", shQuote(data_repo_url(key)), "main"), tmp, timeout = 300)
  if (!r$ok) stop("Hugging Face could not be read for ", key, ":\n  ",
                  paste(tail(r$out, 3), collapse = "\n  "), call. = FALSE)
  data_git(c("ls-tree", "-r", "--name-only", "FETCH_HEAD"), tmp)$out
}


#' Moves one folder of the data root into git, on Hugging Face
#'
#' The first machine to run it - the dataset holding only what Hugging Face
#' put there - commits its files as they stand and pushes them. Every machine
#' after joins: what it has that the dataset lacks is committed and sent;
#' what the dataset has that it lacks comes down. Joining never deletes and
#' never overwrites. A file both hold with different contents stops it, for a
#' person to look at - except a product, which is only ever the job's to
#' publish, and is replaced by the dataset's.
#'
#' @param key Character
#' @param dry_run Logical. Say what would happen, change nothing
#' @return Invisibly, "first", "joined", "stopped", "already" or "dry_run"
data_adopt <- function(key, dry_run = TRUE) {
  repo <- data_repo_dir(key)
  label <- data_repo_label(key)
  if (metadata_in_git(repo)) {
    cat(label, ": already in git on this machine\n", sep = "")
    return(invisible("already"))
  }
  if (!dir.exists(repo)) dir.create(repo, recursive = TRUE)

  remote <- data_remote_files(key)
  first <- all(remote %in% c(".gitattributes", "README.md"))
  here <- data_files_for_git(repo)

  cat("\n", label, " - ", repo, "\n", sep = "")
  cat("  Hugging Face: ", data_repo_url(key), "\n", sep = "")
  if (first) {
    cat("  The dataset is empty: this machine's ", length(here), " files become its first commit\n", sep = "")
  } else {
    new_here <- setdiff(here, remote)
    missing  <- setdiff(remote, c(here, ".gitattributes", ".gitignore"))
    cat("  The dataset holds ", length(remote), " files from the other machine\n", sep = "")
    cat("    ", length(new_here), " here and not there - sent\n", sep = "")
    for (f in head(new_here, 8)) cat("      ", f, "\n", sep = "")
    if (length(new_here) > 8) cat("      ... and ", length(new_here) - 8, " more\n", sep = "")
    cat("    ", length(missing), " there and not here - brought down\n", sep = "")
  }
  if (dry_run) {
    cat("  Dry run - nothing changed\n")
    return(invisible("dry_run"))
  }

  must <- function(r, what) {
    if (!r$ok) stop(label, ": ", what, ":\n  ", paste(tail(r$out, 6), collapse = "\n  "), call. = FALSE)
    r
  }
  must(data_git(c("init", "--quiet", "--initial-branch=main"), repo), "git init failed")
  must(data_git(c("remote", "add", "origin", shQuote(data_repo_url(key))), repo), "could not name the dataset")
  must(data_git(c("fetch", "--quiet", "origin"), repo, timeout = 7200), "could not fetch")
  # On the dataset's history, every file here left exactly as it is
  must(data_git(c("reset", "--quiet", "--mixed", "origin/main"), repo), "could not start from the dataset")
  data_git(c("branch", "--quiet", "--set-upstream-to=origin/main", "main"), repo)
  node <- Sys.info()[["nodename"]]
  lf <- function(lines, path) writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), path)

  if (first) {
    # The test suite's stand-in datasets are plain folders, which carry no
    # large files: it turns them off, and tests what git itself does
    lf(if (isFALSE(getOption("viflo.data_lfs"))) "* -text" else DATA_GITATTRIBUTES,
       file.path(repo, ".gitattributes"))
    lf(DATA_GITIGNORE, file.path(repo, ".gitignore"))
    cat("  Committing ", length(here), " files...\n", sep = "")
    flush.console()
    commit_metadata(paste0(label, " as it stood on ", node, " when it moved to Hugging Face"),
                    repo, data_git)
    cat("  Sending them to Hugging Face - for a large folder this takes a while...\n")
    flush.console()
    must(data_git(c("push", "--quiet", "-u", "origin", "main"), repo, timeout = 14400), "the push failed")
    cat("  ✓ Committed and pushed\n")
    return(invisible("first"))
  }

  #### Joining ####
  st <- data_git(c("status", "--porcelain", "--untracked-files=all"), repo)$out
  code <- substr(st, 1, 2)
  path <- sub('^"(.*)"$', "\\1", substring(st, 4))
  differ <- path[code == " M"]
  if (key == "products") {
    # Only the job publishes: the dataset's products, and nothing of this one's
    must(data_git(c("reset", "--quiet", "--hard", "origin/main"), repo, timeout = 7200), "could not take the products")
    data_git(c("clean", "-fdq"), repo)
    cat("  ✓ Joined - products as the job published them\n")
    return(invisible("joined"))
  }
  if (length(differ) > 0) {
    cat("\n  ! ", length(differ), " file", if (length(differ) != 1) "s",
        " differ from the dataset's copy - nothing sent, nothing changed:\n", sep = "")
    for (f in head(differ, 10)) cat("      ", f, "\n", sep = "")
    cat("  The folder is in git now; look at these before syncing.\n")
    return(invisible("stopped"))
  }
  # What this machine lacks, from the dataset; what it alone has, committed
  # Nothing here differs from the dataset by now, so the whole folder can be
  # named at once - a new machine lacks every file, too many to list on a
  # Windows command line
  gone <- path[code == " D"]
  if (length(gone) > 0) {
    must(data_git(c("checkout", "--", "."), repo, timeout = 7200), "could not bring files down")
  }
  new_here <- path[code == "??"]
  if (length(new_here) > 0) {
    must(data_git(c("add", "--all"), repo, timeout = 3600), "could not stage")
    f <- tempfile(); on.exit(unlink(f), add = TRUE)
    shown <- c(paste0("  ", head(new_here, 50)),
               if (length(new_here) > 50) paste0("  ... and ", length(new_here) - 50, " more"))
    writeBin(charToRaw(paste0(c(paste0(label, " on ", node, " that the other machine had not sent"),
                                "", "Added:", shown), collapse = "\n")), f)
    must(data_git(c("commit", "--quiet", "-F", shQuote(f)), repo), "could not commit")
    must(data_git(c("push", "--quiet", "origin", "HEAD:main"), repo, timeout = 14400), "the push failed")
  }
  cat("  ✓ Joined - ", length(gone), " brought down, ", length(new_here), " sent\n", sep = "")
  invisible("joined")
}
