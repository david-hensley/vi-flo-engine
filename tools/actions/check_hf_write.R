################################################################################
# check_hf_write.R - may this runner write to the Hugging Face datasets?
#
# Run by the weekly job's workflow when "Only check" is ticked. Sends nothing:
# it asks Hugging Face what the token may do, the way git-lfs and git-xet ask
# before an upload, and says what git-lfs is set up to use. The token itself
# is never printed.
################################################################################

token <- Sys.getenv("VI_FLO_HF_TOKEN")
if (!nzchar(token)) stop("VI_FLO_HF_TOKEN is not set")

ask <- function(url, auth, body = NULL) {
  h <- curl::new_handle(timeout = 30)
  headers <- list(Authorization = auth, Accept = "application/vnd.git-lfs+json")
  if (!is.null(body)) {
    headers[["Content-Type"]] <- "application/vnd.git-lfs+json"
    curl::handle_setopt(h, customrequest = "POST", postfields = body)
  }
  do.call(curl::handle_setheaders, c(list(h), headers))
  r <- tryCatch(curl::curl_fetch_memory(url, handle = h), error = function(e) NULL)
  if (is.null(r)) return(list(status = NA, text = "could not be reached"))
  text <- rawToChar(r$content)
  list(status = r$status_code, text = gsub(token, "<token>", text, fixed = TRUE))
}

bearer <- paste("Bearer", token)
basic <- paste("Basic", jsonlite::base64_enc(charToRaw(paste0("vi-flo:", token))))

cat("\nThe token\n")
who <- ask("https://huggingface.co/api/whoami-v2", bearer)
if (identical(who$status, 200L)) {
  w <- jsonlite::fromJSON(who$text, simplifyVector = FALSE)
  at <- w$auth$accessToken
  cat("  belongs to ", w$name, ", role ", at$role, "\n", sep = "")
  for (s in at$fineGrained$scoped) {
    cat("  ", s$entity$type, " ", s$entity$name, ": ",
        paste(unlist(s$permissions), collapse = ", "), "\n", sep = "")
  }
} else {
  cat("  whoami: HTTP ", who$status, " - ", substr(who$text, 1, 200), "\n", sep = "")
}

datasets <- c("vi-flo-engine-device-data", "vi-flo-engine-discrete",
              "vi-flo-engine-products", "vi-flo-engine-photos")
# An object that does not exist, so the answer is an upload action, never "have it"
oid <- paste(rep("0", 64), collapse = "")
batch <- sprintf('{"operation":"upload","transfers":["basic","xet"],"objects":[{"oid":"%s","size":1}]}', oid)

for (d in datasets) {
  cat("\n", d, "\n", sep = "")
  x <- ask(paste0("https://huggingface.co/api/datasets/VI-FLO/", d, "/xet-write-token/main"), bearer)
  cat("  xet write token: HTTP ", x$status,
      if (!identical(x$status, 200L)) paste0(" - ", substr(x$text, 1, 200)), "\n", sep = "")
  b <- ask(paste0("https://huggingface.co/datasets/VI-FLO/", d, ".git/info/lfs/objects/batch"), basic, batch)
  transfer <- tryCatch(jsonlite::fromJSON(b$text)$transfer, error = function(e) NULL)
  cat("  LFS upload batch: HTTP ", b$status,
      if (!is.null(transfer)) paste0(", transfer ", transfer),
      if (!identical(b$status, 200L)) paste0(" - ", substr(b$text, 1, 200)), "\n", sep = "")
}

cat("\nHow git-lfs is set up\n")
cfg <- suppressWarnings(system2("git", c("config", "--global", "--get-regexp", "lfs"),
                                stdout = TRUE, stderr = TRUE))
cat(paste0("  ", cfg), sep = "\n")
cat("\n")

#### A real push, to a throwaway branch ####
# The answers above say what the token may do; this says what happens when
# git-lfs and git-xet actually upload. One small file goes to a branch of its
# own on the device data dataset, which is deleted straight after - main is
# never touched. Tried as the job pushes, then with the login also stored
# where git's credential helpers look, in case git-xet asks there.
source(file.path(Sys.getenv("VI_FLO_ENGINE_ROOT"), "code/functions/setup_functions.R"))
load_all_functions(quiet = TRUE)
repo <- data_repo_dir("device-data")
branch <- paste0("push-test-", format(Sys.time(), "%Y%m%dT%H%M%S", tz = "UTC"))
data_git(c("checkout", "--quiet", "-b", branch), repo)
dir.create(file.path(repo, "push-test"), showWarnings = FALSE)
writeLines(paste("push test", branch), file.path(repo, "push-test", paste0(branch, ".txt")))
data_git(c("add", "push-test"), repo)
data_git(c("commit", "--quiet", "-m", shQuote(paste("Push test", branch))), repo)

show <- function(r) {
  b64 <- jsonlite::base64_enc(charToRaw(paste0("vi-flo:", token)))
  lines <- gsub(b64, "<token>", gsub(token, "<token>", r$out, fixed = TRUE), fixed = TRUE)
  lines <- lines[!grepl("^\\s*$", lines)]
  cat(paste0("    ", tail(lines, 60)), sep = "\n")
}
traced <- c(GIT_TRACE = "1", GIT_TRANSFER_TRACE = "1", GIT_CURL_VERBOSE = "0", RUST_LOG = "info")
old <- Sys.getenv(names(traced), unset = NA)
do.call(Sys.setenv, as.list(traced))

cat("\nPush as the job pushes\n")
a <- data_git(c("push", "origin", paste0(branch, ":", branch)), repo, timeout = 600)
cat("  ", if (a$ok) "worked" else "FAILED", "\n", sep = "")
show(a)

if (!a$ok) {
  cat("\nPush with the login also in a credential store\n")
  store <- file.path(Sys.getenv("RUNNER_TEMP", tempdir()), "hf-credentials")
  writeLines(paste0("https://vi-flo:", token, "@huggingface.co"), store)
  Sys.chmod(store, "600")
  b <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(repo),
      "-c", shQuote(paste0("credential.helper=store --file=", store)),
      "push", "origin", paste0(branch, ":", branch)), stdout = TRUE, stderr = TRUE, timeout = 600)),
    error = function(e) structure(conditionMessage(e), status = 1L))
  b <- list(ok = is.null(attr(b, "status")), out = as.character(b))
  cat("  ", if (b$ok) "worked" else "FAILED", "\n", sep = "")
  show(b)
  unlink(store)
}

for (v in names(old)) if (is.na(old[[v]])) Sys.unsetenv(v) else do.call(Sys.setenv, as.list(old[v]))
del <- data_git(c("push", "--quiet", "origin", "--delete", branch), repo)
cat("\nThrowaway branch ", if (del$ok) "deleted" else "NOT deleted - remove it on Hugging Face", "\n\n", sep = "")
