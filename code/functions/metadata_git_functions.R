################################################################################
#                         METADATA IN GIT                                      #
#                                                                              #
# metadata/internal is a git repository of its own, vi-flo-engine-metadata on  #
# GitHub, and git - not Box - carries it between machines. Box carries whole   #
# files, so two machines that each changed a table kept one version and lost  #
# the other; git keeps both changes, and says so when they cannot be joined.   #
#                                                                              #
# Every way in syncs, so nobody has to remember to:                            #
#                                                                              #
#   - the launcher and start.R, on opening: anything left uncommitted is       #
#     committed, then the other machine's work is pulled                       #
#   - the metadata manager, on quitting: the session is committed, its        #
#     maintenance entries in the message, and pushed                           #
#   - the weekly job: pulled before it writes, committed and pushed after      #
#                                                                              #
# metadata_sync() does all three. Pulls rebase - this machine's commits are    #
# laid on top of the other's - so the history stays one line. Two machines     #
# that changed the same table stop the sync: the rebase is undone, nothing is  #
# lost, and the files are named. Offline, the commit is kept here and goes     #
# out with the next sync that can reach GitHub.                                #
#                                                                              #
# Only a folder holding .git is touched. A sandbox and the test suite's        #
# throwaway roots copy the tables but not .git, so nothing they do can reach   #
# GitHub.                                                                      #
################################################################################


# Where the metadata's history lives
METADATA_REPO_URL <- "https://github.com/david-hensley/vi-flo-engine-metadata.git"

# What the repository never holds. backups/ is where the data layer kept a
# copy of each table before a session changed it, until v2.11 - a machine
# that has not yet zipped them away must not commit them. station_photos/ is
# where the photos lived until v2.10, in case an old copy ever turns up there
METADATA_GITIGNORE <- c(
  "backups/",
  "station_photos/",
  "*.partial",
  ".Rhistory",
  ".RData",
  ".Rproj.user/",
  "Thumbs.db",
  ".DS_Store",
  "~$*"
)

# Byte for byte. Git otherwise may rewrite line endings on Windows, and every
# table would then differ from what the data layer wrote.
#
# The logs the weekly job writes only ever gain rows, on whichever side wrote
# them. When both sides added rows since they last met, git would stop on the
# file; union keeps both sides' rows instead. Only for these: a table edited
# on both sides must still stop, to be resolved with resolve_conflict()
METADATA_UNION_LOGS <- c("download_log", "run_log", "snapshot_log")

#' What a metadata repository's .gitattributes holds
metadata_gitattributes <- function() {
  files <- vapply(TABLE_SCHEMA[METADATA_UNION_LOGS], `[[`, "", "file")
  c("* -text", paste(files, "-text merge=union"))
}


#' A file written with LF line endings, as git keeps its own files
write_lines_lf <- function(lines, path) {
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), path)
}


#' Brings a repository's .gitattributes up to what this code says
#'
#' Rewritten only when it differs, and then committed with the next change, so
#' a rule added in a release reaches every machine by its next sync.
#'
#' @param repo Character
#' @param lines Character. What it should hold
#' @return Invisibly, TRUE if it was rewritten
ensure_gitattributes <- function(repo, lines = metadata_gitattributes()) {
  path <- file.path(repo, ".gitattributes")
  now <- if (file.exists(path)) readLines(path, warn = FALSE) else character(0)
  if (identical(now, lines)) return(invisible(FALSE))
  write_lines_lf(lines, path)
  invisible(TRUE)
}


#' The metadata repository's folder on this machine
metadata_repo <- function() wds("meta_internal")


#' Whether this machine's metadata is a git repository yet
#'
#' @param repo Character. The folder
#' @return TRUE or FALSE
metadata_in_git <- function(repo = metadata_repo()) {
  dir.exists(file.path(repo, ".git"))
}


#' Runs git in the metadata repository
#'
#' Unlike git_run(), keeps the error text and the exit status: a refused push
#' or a conflict has to be reported in git's own words. Gives git an identity
#' where the machine has none, so the weekly job can commit.
#'
#' @param args Character vector of arguments
#' @param repo Character. The folder
#' @param timeout Numeric. Seconds before giving up
#' @return List: ok (TRUE/FALSE), out (character, stdout and stderr)
meta_git <- function(args, repo = metadata_repo(), timeout = 60) {
  who <- meta_git_identity(repo)
  out <- tryCatch(
    suppressWarnings(system2("git", c("-C", shQuote(repo), who,
                                      "-c", "core.quotepath=off", args),
                             stdout = TRUE, stderr = TRUE, timeout = timeout)),
    error = function(e) structure(conditionMessage(e), status = 127L))
  status <- attr(out, "status")
  list(ok = is.null(status) || identical(as.integer(status), 0L),
       out = as.character(out))
}


# The identity each repository commits under, asked of git once a session:
# every git call is a process, and on Windows a slow one to start
.meta_git_identities <- new.env(parent = emptyenv())

#' The -c arguments giving git an identity, where the machine has none
meta_git_identity <- function(repo) {
  key <- normalizePath(repo, winslash = "/", mustWork = FALSE)
  if (!is.null(.meta_git_identities[[key]])) return(.meta_git_identities[[key]])
  email <- suppressWarnings(tryCatch(
    system2("git", c("-C", shQuote(repo), "config", "user.email"),
            stdout = TRUE, stderr = FALSE, timeout = 10),
    error = function(e) character(0)))
  who <- character(0)
  if (length(email) == 0 || !nzchar(email[1])) {
    node <- Sys.info()[["nodename"]]
    who <- c("-c", shQuote(paste0("user.name=VI-FLO on ", node)),
             "-c", shQuote(paste0("user.email=vi-flo@", tolower(node), ".local")))
  }
  assign(key, who, envir = .meta_git_identities)
  who
}


#' The files that differ from the last commit
#'
#' @param repo Character
#' @return Character vector of paths, relative to the repository
metadata_changed_files <- function(repo = metadata_repo(), git = meta_git) {
  r <- git(c("status", "--porcelain", "--untracked-files=all"), repo)
  if (!r$ok || length(r$out) == 0) return(character(0))
  sub('^"(.*)"$', "\\1", substring(r$out, 4))
}


#' Commits every change in the metadata
#'
#' The message's first line says what happened; the changed tables are listed
#' after it, so a history read a year from now says what each commit touched
#' without opening it.
#'
#' Also the way to commit by hand, and what a migration calls once it has
#' written - commit_metadata("Moved fb1's loggers to fb2").
#'
#' @param message Character. First line, then any further lines
#' @param repo Character
#' @param git Function. How git is run - meta_git() for GitHub, data_git()
#'   for Hugging Face
#' @return Invisibly, the files committed - empty when there was nothing to
#'   commit
commit_metadata <- function(message, repo = metadata_repo(), git = meta_git) {
  if (!metadata_in_git(repo)) {
    stop("This machine's ", basename(repo), " is not in git yet", call. = FALSE)
  }
  files <- metadata_changed_files(repo, git)
  if (length(files) == 0) return(invisible(character(0)))

  add <- git(c("add", "--all"), repo, timeout = 3600)
  if (!add$ok) stop("git could not stage the changes:\n  ",
                    paste(add$out, collapse = "\n  "), call. = FALSE)

  text <- c(message, "", "Changed:", paste0("  ", head(files, 50)),
            if (length(files) > 50) paste0("  ... and ", length(files) - 50, " more"))
  f <- tempfile(fileext = ".txt")
  on.exit(unlink(f), add = TRUE)
  writeBin(charToRaw(enc2utf8(paste0(paste(text, collapse = "\n"), "\n"))), f)

  done <- git(c("commit", "--quiet", "-F", shQuote(f)), repo)
  if (!done$ok) stop("git could not commit the changes:\n  ",
                     paste(done$out, collapse = "\n  "), call. = FALSE)
  invisible(files)
}


#' What git said when a push failed, without its progress meters
#'
#' A push's output is mostly progress lines redrawn in place - "Uploading LFS
#' objects: 0% (0/11)" - with the reason somewhere among them. Each redraw is
#' split onto its own line and the meters dropped, so the reason is what shows.
#'
#' @param out Character. git's output
#' @return Character. At most its last 15 lines that say something
push_error_lines <- function(out) {
  lines <- trimws(unlist(strsplit(as.character(out), "[\r\n]+")))
  lines <- lines[nzchar(lines)]
  meter <- grepl("^(Uploading|Downloading|Counting|Compressing|Writing|Enumerating|Delta|Total)\\b.*(\\d+%|done\\.?\\s*$)",
                 lines) & !grepl("error|fatal|denied|refused|forbidden|unauthori", lines, ignore.case = TRUE)
  lines <- lines[!meter]
  if (!length(lines)) return("(git gave no reason)")
  tail(unique(lines), 15)
}


#' Commits, pulls the other machine's work, and pushes
#'
#' In that order. Committing first means the pull never has to set anything
#' aside; pulling before pushing means the push is only ever this machine's
#' commits laid on top of the other's.
#'
#' Never stops the caller. Each way it can fail is returned and said:
#'
#'   offline   GitHub could not be reached. Anything committed stays here and
#'             goes with the next sync
#'   conflict  this machine and the other changed the same table. The rebase
#'             is undone, so this machine is exactly as it was, its commits
#'             kept; nothing is pushed until resolve_conflict() joins the two
#'   unpushed  pulled, but the push was refused
#'
#' The same sync serves the data's repositories on Hugging Face - see
#' data_sync() - given their own way of running git, a name for its lines, and
#' longer to push a week's files.
#'
#' @param message Character. The commit message, if there is anything to commit
#' @param repo Character
#' @param quiet Logical. Say nothing when nothing happened
#' @param git Function. meta_git() or data_git()
#' @param label Character. What its lines begin with
#' @param host Character. Where the other machine's work is, as said
#' @param push_timeout Numeric. Seconds a push may take
#' @return Invisibly, a list: status ("ok", "offline", "conflict", "unpushed",
#'   "not_in_git", "failed"), committed, pulled, pushed, conflicts, detail
metadata_sync <- function(message, repo = metadata_repo(), quiet = FALSE, git = meta_git,
                          label = "Metadata", host = "GitHub", push_timeout = 60,
                          attributes = metadata_gitattributes()) {
  res <- list(status = "ok", committed = character(0), pulled = 0L, pushed = 0L,
              conflicts = character(0), detail = character(0))
  if (!metadata_in_git(repo)) {
    res$status <- "not_in_git"
    return(invisible(res))
  }
  say <- function(...) cat("  ", label, ": ", ..., "\n", sep = "")

  # A rebase left half-done - by a crash, or by hand - is not something to
  # build on. Undone, so the sync starts from this machine's own commits
  if (dir.exists(file.path(repo, ".git", "rebase-merge")) ||
      dir.exists(file.path(repo, ".git", "rebase-apply"))) {
    git(c("rebase", "--abort"), repo)
  }

  if (!is.null(attributes)) ensure_gitattributes(repo, attributes)

  res$committed <- tryCatch(commit_metadata(message, repo, git), error = function(e) {
    res$detail <<- conditionMessage(e)
    NULL
  })
  if (is.null(res$committed)) {
    res$status <- "failed"
    say("could not commit - ", res$detail)
    return(invisible(res))
  }
  if (length(res$committed) > 0) {
    say("committed ", length(res$committed), " changed file",
        if (length(res$committed) != 1) "s", " - ",
        paste(head(res$committed, 4), collapse = ", "),
        if (length(res$committed) > 4) ", ...")
  }

  fetched <- git(c("fetch", "--quiet", "origin"), repo, timeout = 120)
  if (!fetched$ok) {
    res$status <- "offline"
    res$detail <- fetched$out
    ahead <- metadata_count("origin/main..HEAD", repo, git)
    say(host, " could not be reached - working on this machine's copy",
        if (!is.na(ahead) && ahead > 0) paste0("; ", ahead, " commit",
                                               if (ahead != 1) "s", " to send next time"))
    return(invisible(res))
  }

  has_remote <- git(c("rev-parse", "--verify", "--quiet", "origin/main"), repo)$ok
  if (has_remote) {
    res$pulled <- metadata_count("HEAD..origin/main", repo, git)
    if (!is.na(res$pulled) && res$pulled > 0) {
      rb <- git(c("rebase", "--quiet", "origin/main"), repo, timeout = 3600)
      if (!rb$ok) {
        git(c("rebase", "--abort"), repo)
        mine   <- git(c("diff", "--name-only", "origin/main...HEAD"), repo)$out
        theirs <- git(c("diff", "--name-only", "HEAD...origin/main"), repo)$out
        res$status <- "conflict"
        res$conflicts <- intersect(mine, theirs)
        res$detail <- rb$out
        cat("\n  ! ", label, ": this machine and the other both changed ",
            paste(res$conflicts, collapse = ", "), "\n", sep = "")
        cat("    Nothing was lost, and nothing was sent. This machine's copy is as\n")
        cat("    it was. resolve_conflict(", if (identical(label, "Metadata")) "" else
              paste0("\"", data_key_for_label(label), "\""),
            ") shows what differs and asks which to keep.\n\n", sep = "")
        return(invisible(res))
      }
      say("pulled ", res$pulled, " commit", if (res$pulled != 1) "s",
          " from the other machine")
    }
  }

  res$pushed <- if (has_remote) metadata_count("origin/main..HEAD", repo, git) else 1L
  if (!is.na(res$pushed) && res$pushed > 0) {
    pushed <- git(c("push", "--quiet", "origin", "HEAD:main"), repo, timeout = push_timeout)
    # Hugging Face sometimes misses one file's contents among many - "No file
    # uploaded for oid" - and refuses the commit; on 7 December one of 106,
    # fine on the next try. So send the large files again, then the commit,
    # once
    if (!pushed$ok && any(grepl("No file uploaded for oid|pointer pointed to a file that does not exist",
                                pushed$out, ignore.case = TRUE))) {
      say("a file's contents did not arrive - sending them again")
      git(c("lfs", "push", "origin", "HEAD"), repo, timeout = push_timeout)
      pushed <- git(c("push", "--quiet", "origin", "HEAD:main"), repo, timeout = push_timeout)
    }
    if (!pushed$ok) {
      res$status <- "unpushed"
      res$detail <- push_error_lines(pushed$out)
      say("could not push - git said:")
      cat(paste0("    ", res$detail), sep = "\n")
      return(invisible(res))
    }
    say("sent ", res$pushed, " commit", if (res$pushed != 1) "s", " to ", host)
  }

  if (!quiet && length(res$committed) == 0 && res$pulled %in% 0L && res$pushed %in% 0L) {
    say("up to date")
  }
  invisible(res)
}


#' Commits in a range, or NA
metadata_count <- function(range, repo = metadata_repo(), git = meta_git) {
  r <- git(c("rev-list", "--count", range), repo)
  if (!r$ok || length(r$out) == 0) return(NA_integer_)
  suppressWarnings(as.integer(r$out[1]))
}


#' The metadata commit a product was built from, for its manifest
#'
#' The short hash, with "-dirty" when the tables differ from it - a build run
#' by hand partway through a session. NA where the metadata is not in git.
#'
#' @param repo Character
#' @return Character
metadata_commit_id <- function(repo = metadata_repo()) {
  if (!metadata_in_git(repo)) return(NA_character_)
  head <- meta_git(c("rev-parse", "--short", "HEAD"), repo)
  if (!head$ok || length(head$out) == 0) return(NA_character_)
  paste0(head$out[1], if (length(metadata_changed_files(repo)) > 0) "-dirty" else "")
}


#' The commit message for a metadata manager session
#'
#' One line saying where, then a line for each maintenance entry the session
#' logged - the same lines the manager shows on quitting.
#'
#' @param new_rows Data frame of maintenance log rows, or NULL
#' @return Character vector of lines
metadata_session_message <- function(new_rows = NULL) {
  node <- Sys.info()[["nodename"]]
  n <- if (is.null(new_rows)) 0L else nrow(new_rows)
  first <- if (n == 0) paste0("Metadata manager on ", node)
           else paste0("Metadata manager on ", node, ": ", n, " entr",
                       if (n == 1) "y" else "ies")
  if (n == 0) return(first)
  lines <- vapply(seq_len(n), function(i) {
    trimws(paste(as.character(new_rows$field_visit_date[i]), new_rows$station_id[i],
                 new_rows$action_type[i]))
  }, character(1))
  c(first, "", lines)
}


#' The metadata folder's path within the data root - "metadata/internal"
metadata_rel_path <- function(repo = metadata_repo()) {
  root <- normalizePath(Sys.getenv("VI_FLO_DATA_ROOT"), winslash = "/", mustWork = FALSE)
  full <- normalizePath(repo, winslash = "/", mustWork = FALSE)
  if (!startsWith(full, paste0(root, "/"))) {
    stop("The metadata folder is not inside the data root", call. = FALSE)
  }
  substring(full, nchar(root) + 2)
}


#' The state of the metadata repository, for start.R
#'
#' @param fetch Logical. Ask GitHub
#' @return List as git_state(), plus in_git
metadata_git_state <- function(fetch = TRUE) {
  repo <- tryCatch(metadata_repo(), error = function(e) NULL)
  if (is.null(repo) || !metadata_in_git(repo)) return(list(in_git = FALSE))
  c(list(in_git = TRUE), git_state(repo, fetch = fetch))
}


#' Moves this machine's metadata into git
#'
#' The first machine to run it makes the repository's first commit - its
#' tables as they stand - and pushes it. Every machine after joins: its tables
#' are compared with that first commit, which is the state both machines last
#' shared through Box, and anything it has changed since - the weekly job's
#' download log, say - is committed and laid on top of what the first machine
#' has pushed since. A table both changed stops it, saying which; nothing is
#' lost.
#'
#' Run once on each machine by move_metadata_to_git_v2.10.R, retired in v2.11.
#'
#' @param url Character. The repository on GitHub, empty or not
#' @param repo Character. This machine's metadata folder
#' @param dry_run Logical. Say what would happen, and change nothing
#' @return Invisibly, "first", "joined", "conflict", or "dry_run"
metadata_adopt <- function(url = METADATA_REPO_URL, repo = metadata_repo(), dry_run = TRUE) {
  if (metadata_in_git(repo)) {
    cat("This machine's metadata is already in git:\n  ", repo, "\n", sep = "")
    return(invisible("already"))
  }

  remote <- tryCatch(suppressWarnings(
    system2("git", c("ls-remote", "--heads", shQuote(url)), stdout = TRUE, stderr = TRUE,
            timeout = 30)), error = function(e) structure("git could not be run", status = 1L))
  if (!is.null(attr(remote, "status")) && attr(remote, "status") != 0) {
    stop("GitHub could not be reached, or refused:\n  ",
         paste(remote, collapse = "\n  "), call. = FALSE)
  }
  first <- !any(grepl("refs/heads/main$", remote))

  files <- list.files(repo, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  ignored <- grepl("^(backups|station_photos|\\.Rproj\\.user)/", files) |
    grepl("(\\.partial|\\.Rhistory|\\.RData|Thumbs\\.db|\\.DS_Store)$", files) |
    grepl("(^|/)~\\$", files)
  tracked <- files[!ignored]

  cat("\nMetadata folder: ", repo, "\n", sep = "")
  cat("GitHub:          ", url, "\n\n", sep = "")
  if (first) {
    cat("The repository is empty: this machine's tables become its first commit.\n\n")
  } else {
    cat("The repository already holds the other machine's metadata: this machine\n")
    cat("joins it, keeping anything it has changed since the two last matched.\n\n")
  }
  cat(length(tracked), " files go into git", sep = "")
  if (any(ignored)) cat(" (", sum(ignored), " left out - backups and clutter)", sep = "")
  cat(":\n")
  for (f in tracked) cat("  ", f, "\n", sep = "")

  if (dry_run) {
    cat("\nDry run - nothing changed.\n")
    return(invisible("dry_run"))
  }

  #### The repository, here ####
  if (!file.exists(file.path(repo, ".gitignore"))) {
    write_lines_lf(METADATA_GITIGNORE, file.path(repo, ".gitignore"))
  }
  if (!file.exists(file.path(repo, ".gitattributes"))) {
    write_lines_lf(metadata_gitattributes(), file.path(repo, ".gitattributes"))
  }
  must <- function(r, what) {
    if (!r$ok) stop(what, ":\n  ", paste(r$out, collapse = "\n  "), call. = FALSE)
    r
  }
  must(meta_git(c("init", "--quiet", "--initial-branch=main"), repo), "git init failed")
  must(meta_git(c("remote", "add", "origin", shQuote(url)), repo), "Could not name the remote")
  node <- Sys.info()[["nodename"]]

  if (first) {
    commit_metadata(paste0("Metadata as it stood on ", node, " when it moved to git"), repo)
    must(meta_git(c("push", "--quiet", "-u", "origin", "main"), repo, timeout = 120),
         "The first push failed")
    cat("\n✓ Committed and pushed - ", length(tracked), " files.\n", sep = "")
    return(invisible("first"))
  }

  #### Joining ####
  # HEAD at the first machine's first commit, the tables left exactly as they
  # are: what then differs is what this machine changed since
  must(meta_git(c("fetch", "--quiet", "origin"), repo, timeout = 120), "Could not fetch")
  root <- must(meta_git(c("rev-list", "--max-parents=0", "origin/main"), repo),
               "Could not find the first commit")$out[1]
  must(meta_git(c("reset", "--quiet", "--mixed", root), repo), "Could not set the starting point")
  mine <- commit_metadata(paste0("Changes on ", node, " since the metadata moved to git"), repo)
  if (length(mine) > 0) {
    cat("\nChanged on this machine since the move, committed:\n")
    for (f in mine) cat("  ", f, "\n", sep = "")
  } else {
    cat("\nNothing changed on this machine since the move.\n")
  }
  meta_git(c("branch", "--quiet", "--set-upstream-to=origin/main", "main"), repo)

  synced <- metadata_sync("Metadata", repo, quiet = TRUE)
  if (identical(synced$status, "conflict")) return(invisible("conflict"))
  if (!identical(synced$status, "ok")) {
    stop("Joined, but the sync did not finish: ", synced$status, call. = FALSE)
  }
  cat("\n✓ Joined - this machine's metadata now syncs through git.\n")
  invisible("joined")
}


#' The sync the launcher and start.R run on opening
#'
#' Anything left uncommitted - a session that ended without quitting the
#' manager, a change made at the console - is committed first, as found, then
#' the other machine's work is pulled. Says nothing where the metadata is not
#' in git yet.
#'
#' @param ask Logical. On a conflict, ask whether to go on - the launcher does,
#'   since the menu changes tables
#' @return TRUE to go on, FALSE to stop
metadata_sync_on_opening <- function(ask = FALSE) {
  repo <- tryCatch(metadata_repo(), error = function(e) NULL)
  if (is.null(repo) || !metadata_in_git(repo)) return(TRUE)
  cat("  Syncing the metadata with GitHub...\n")
  flush.console()
  res <- metadata_sync(paste0("Changes found uncommitted when ", Sys.info()[["nodename"]],
                              " opened a session"), repo)
  if (!identical(res$status, "conflict") || !ask) {
    cat("\n")
    return(TRUE)
  }
  ui_yes_no("Open the metadata manager anyway?", allow_quit = FALSE) == "Y"
}


#' The dataset key a sync's label stands for, for resolve_conflict()
data_key_for_label <- function(label) {
  if (!exists("DATA_REPOS")) return("")
  k <- DATA_REPOS$key[DATA_REPOS$label == label]
  if (length(k)) k[1] else ""
}


#' Joins this machine's work and the cloud's when both changed the same file
#'
#' What a sync stops on and says so. Merges the cloud's commits into this
#' machine's, and for each file both changed, shows what differs and asks
#' which to keep: this machine's version, the cloud's, or - for a table -
#' every row either has. The result is committed and sent. Quitting before
#' the end leaves everything as it was.
#'
#' @param where "metadata", or a dataset's key such as "discrete"
#' @param repo Character. The folder, if not this machine's own
#' @return Invisibly, "resolved", "nothing", or "stopped"
resolve_conflict <- function(where = "metadata", repo = NULL) {
  if (where == "metadata") {
    if (is.null(repo)) repo <- metadata_repo()
    git <- meta_git; label <- "Metadata"
  } else {
    if (is.null(repo)) repo <- data_repo_dir(where)
    git <- data_git; label <- data_repo_label(where)
  }
  if (!metadata_in_git(repo)) stop(label, " is not in git on this machine", call. = FALSE)
  must <- function(r, what) {
    if (!r$ok) stop(what, ":\n  ", paste(tail(r$out, 4), collapse = "\n  "), call. = FALSE)
    r
  }
  commit_metadata(paste0("Changes on ", Sys.info()[["nodename"]], " before resolving a conflict"), repo, git)
  must(git(c("fetch", "--quiet", "origin"), repo, timeout = 600), "The cloud could not be reached")

  merged <- git(c("merge", "--no-edit", "--no-ff", "origin/main"), repo, timeout = 3600)
  files <- git(c("diff", "--name-only", "--diff-filter=U"), repo)$out
  if (merged$ok || length(files) == 0) {
    if (!merged$ok) {
      git(c("merge", "--abort"), repo)
      stop("The merge failed:\n  ", paste(tail(merged$out, 4), collapse = "\n  "), call. = FALSE)
    }
    cat("\n  ", label, ": nothing to choose - the two joined by themselves.\n", sep = "")
    metadata_sync("Joined", repo, quiet = TRUE, git = git, label = label)
    return(invisible("nothing"))
  }

  stop_here <- function() {
    git(c("merge", "--abort"), repo)
    cat("\n  Stopped - everything is as it was before.\n\n")
    invisible("stopped")
  }
  cat("\n  ", label, ": ", length(files), " file", if (length(files) != 1) "s",
      " changed both here and in the cloud\n", sep = "")

  for (f in files) {
    path <- file.path(repo, f)
    side <- function(stage) {
      must(git(c("checkout", paste0("--", stage), "--", shQuote(f)), repo), paste("Could not read", f))
      table_name <- sub("\\.csv$", "", basename(f))
      rows <- if (where == "metadata" && grepl("\\.csv$", f) && dirname(f) == ".")
        tryCatch(read_table(table_name, path = path, remember = FALSE), error = function(e) NULL) else NULL
      list(bytes = readBin(path, "raw", file.size(path)), rows = rows)
    }
    mine <- side("ours"); theirs <- side("theirs")
    is_table <- !is.null(mine$rows) && !is.null(theirs$rows) && identical(names(mine$rows), names(theirs$rows))

    cat("\n  ", f, "\n", sep = "")
    if (is_table) {
      key <- function(d) do.call(paste, c(lapply(d, as.character), sep = "\r"))
      only_mine <- mine$rows[!key(mine$rows) %in% key(theirs$rows), , drop = FALSE]
      only_theirs <- theirs$rows[!key(theirs$rows) %in% key(mine$rows), , drop = FALSE]
      show <- function(title, d) {
        cat("    ", title, ": ", nrow(d), "\n", sep = "")
        if (nrow(d) == 0) return(invisible())
        op <- options(width = 200); on.exit(options(op))
        out <- utils::capture.output(print(utils::head(d, 10), row.names = FALSE))
        cat(paste0("      ", out), sep = "\n")
        if (nrow(d) > 10) cat("      ... and ", nrow(d) - 10, " more\n", sep = "")
      }
      show("rows only on this machine", only_mine)
      show("rows only in the cloud", only_theirs)
      cat("    A row changed on one side shows as one row on each - its old and new versions.\n")
    } else {
      cat("    not a table - one version or the other must be kept\n")
    }

    choices <- c("1" = "keep this machine's", "2" = "keep the cloud's")
    if (is_table) choices <- c(choices, "3" = "keep every row either has")
    for (k in names(choices)) cat("    ", k, "  ", choices[[k]], "\n", sep = "")
    cat("    q  stop, changing nothing\n")
    pick <- ""
    while (!pick %in% c(names(choices), "q")) pick <- tolower(trimws(readline("    Which? ")))
    if (pick == "q") return(stop_here())

    if (pick == "1") writeBin(mine$bytes, path)
    if (pick == "2") writeBin(theirs$bytes, path)
    if (pick == "3") {
      both <- rbind(mine$rows, only_theirs)
      write_table(sub("\\.csv$", "", basename(f)), both, path = path, guard = FALSE)
    }
    must(git(c("add", "--", shQuote(f)), repo), paste("Could not stage", f))
  }

  must(git(c("commit", "--quiet", "--no-edit"), repo), "Could not commit the joined version")
  cat("\n")
  metadata_sync("Joined after a conflict", repo, git = git, label = label,
                host = if (where == "metadata") "GitHub" else "Hugging Face",
                push_timeout = if (where == "metadata") 60 else 7200,
                attributes = if (where == "metadata") metadata_gitattributes() else NULL)
  invisible("resolved")
}

