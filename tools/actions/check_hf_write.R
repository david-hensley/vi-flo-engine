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

