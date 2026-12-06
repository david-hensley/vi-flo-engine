################################################################################
#                         THE WEEKLY EMAIL                                     #
#                                                                              #
# Every run of the weekly job ends in one email: the outcome in the subject,   #
# and the to-do list when it ran, or the error and the log's last lines when   #
# it failed. It always comes, so its absence says something too: a Monday     #
# without one is a Monday the job did not run.                                 #
#                                                                              #
# Sent through Cloudflare's Email Sending, from engine@vi-flo.org, to the     #
# addresses in VI_FLO_EMAIL_TO - separated by semicolons, kept with the API    #
# tokens rather than in this public repository. On Cloudflare's free plan     #
# each must be a verified destination address of the account. Replies to      #
# engine@vi-flo.org are forwarded by Email Routing.                            #
#                                                                              #
# A problem sending never fails the job: it is said, and the job goes on.     #
################################################################################


EMAIL_FROM <- "VI-FLO Engine <engine@vi-flo.org>"


#' The addresses the weekly email goes to
#'
#' @return Character, possibly empty
email_recipients <- function() {
  to <- trimws(strsplit(Sys.getenv("VI_FLO_EMAIL_TO"), ";", fixed = TRUE)[[1]])
  to[nzchar(to)]
}


#' Sends one email through Cloudflare
#'
#' Closed by viflo.offline, like every call outward, so no test can send.
#'
#' @param subject,html,text Character
#' @param to Character. Addresses
#' @return TRUE when Cloudflare accepted it; otherwise FALSE, with why as the
#'   attribute "problem"
send_email <- function(subject, html, text, to = email_recipients()) {
  no <- function(why) structure(FALSE, problem = why)
  if (isTRUE(getOption("viflo.offline"))) return(no("email is off limits here (viflo.offline)"))
  token <- Sys.getenv("CLOUDFLARE_EMAIL_TOKEN"); account <- Sys.getenv("CLOUDFLARE_ACCOUNT_ID")
  if (!nzchar(token) || !nzchar(account)) return(no("CLOUDFLARE_EMAIL_TOKEN or CLOUDFLARE_ACCOUNT_ID is not set"))
  if (length(to) == 0) return(no("VI_FLO_EMAIL_TO is not set"))

  body <- jsonlite::toJSON(list(from = EMAIL_FROM, to = if (length(to) == 1) to else I(to),
                                subject = subject, html = html, text = text), auto_unbox = TRUE)
  h <- curl::new_handle(timeout = 60)
  curl::handle_setheaders(h, "Authorization" = paste("Bearer", token), "Content-Type" = "application/json")
  curl::handle_setopt(h, postfields = as.character(body))
  r <- tryCatch(curl::curl_fetch_memory(paste0("https://api.cloudflare.com/client/v4/accounts/",
                                               account, "/email/sending/send"), handle = h),
                error = function(e) e)
  if (inherits(r, "error")) return(no(conditionMessage(r)))
  answer <- tryCatch(jsonlite::fromJSON(rawToChar(r$content), simplifyVector = FALSE), error = function(e) NULL)
  if (r$status_code == 200 && isTRUE(answer$success)) return(TRUE)
  why <- if (!is.null(answer$errors) && length(answer$errors)) answer$errors[[1]]$message else rawToChar(r$content)
  no(paste0("Cloudflare answered ", r$status_code, ": ", substr(why, 1, 120)))
}


#' Text made safe to put in HTML
html_escape <- function(x) {
  x <- gsub("&", "&amp;", x, fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  gsub(">", "&gt;", x, fixed = TRUE)
}


#' A console heading in sentence case: "KNOWN BROKEN - NEEDS A VISIT" becomes
#' "Known broken - needs a visit"
sentence_case <- function(x) {
  x <- gsub(" +", " ", tolower(x))
  paste0(toupper(substr(x, 1, 1)), substring(x, 2))
}


#' The email's frame: masthead, an outcome box, the body, the footer
#'
#' @param when POSIXct. The run's start
#' @param outcome "ran", "problems" or "failed"
#' @param title,detail Character. The outcome box's line and the lines under it
#' @param body Character. HTML
#' @param footer Character. HTML, the footer's first line
#' @return Character, the whole document
email_page <- function(when, outcome, title, detail, body, footer) {
  tone <- switch(outcome,
                 ran      = c(bg = "#eef7f0", edge = "#2e8b57", ink = "#1f6b40", mark = "&#10003;"),
                 problems = c(bg = "#fdf4e3", edge = "#c98a12", ink = "#8a5d07", mark = "!"),
                 failed   = c(bg = "#fbeceb", edge = "#b3261e", ink = "#9b1f19", mark = "&#10007;"))
  paste0(
'<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>VI-FLO weekly</title></head>
<body style="margin:0;background:#e9edf1;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#e9edf1;"><tr><td align="center" style="padding:16px 12px;">
<table role="presentation" width="640" cellpadding="0" cellspacing="0" style="width:640px;max-width:100%;background:#ffffff;border-radius:6px;overflow:hidden;font-family:Segoe UI,Arial,Helvetica,sans-serif;color:#1d2a36;">
<tr><td style="background:#0E2A42;padding:22px 28px 18px;">
<div style="font-family:Arial Black,Arial,Helvetica,sans-serif;font-weight:900;font-size:26px;letter-spacing:0.5px;color:#ffffff;">VI<span style="color:#F7AC3C;">&#8594;</span>FLO</div>
<div style="font-size:14px;color:#F7AC3C;margin-top:4px;">Weekly run &middot; ', format(when, "%A %e %B %Y"), '</div>
</td></tr>
<tr><td style="padding:20px 28px 6px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:', tone[["bg"]], ';border-left:4px solid ', tone[["edge"]], ';border-radius:3px;"><tr><td style="padding:12px 16px;">
<div style="font-size:17px;font-weight:600;color:', tone[["ink"]], ';">', tone[["mark"]], ' ', html_escape(title), '</div>
<div style="font-size:13px;color:#3c4a56;margin-top:4px;line-height:1.5;">', paste(html_escape(detail), collapse = "<br>"), '</div>
</td></tr></table>
</td></tr>
', body, '
<tr><td style="padding:26px 28px 22px;"><div style="border-top:1px solid #d7dde3;padding-top:12px;font-size:12px;color:#6b7680;line-height:1.6;">',
footer, '<br>Sent by the VI-FLO Engine &middot; replies to engine@vi-flo.org reach David.</div></td></tr>
</table></td></tr></table></body></html>')
}


#' The to-do list as the email's body
#'
#' The console's sections in the same order, in sentence case. A section with
#' rows shows them, the urgent ones marked; the clear ones collapse into one
#' line each at the end of their half, so a quiet week reads short.
#'
#' @param todo Data frame from get_network_todo()
#' @param meta Device metadata, for device names
#' @return Character, HTML rows
todo_html <- function(todo, meta = tryCatch(load_zentra_metadata(), error = function(e) NULL)) {
  errs <- todo[todo$type == "error", , drop = FALSE]
  work <- todo[todo$type != "error", , drop = FALSE]
  n <- nrow(work); n_high <- sum(work$severity == "high", na.rm = TRUE)
  out <- paste0('<tr><td style="padding:14px 28px 0;font-size:15px;color:#3c4a56;"><b style="color:#1d2a36;">',
                if (n == 0) "Nothing needs attention" else paste0(n, " thing", if (n != 1) "s", " worth a look"),
                '</b>', if (n_high > 0) paste0(' &middot; <span style="color:#b5521b;">&#9679;</span> ', n_high,
                                               ' most urgent'), '</td></tr>')
  cell <- "padding:6px 8px;"
  for (half in list(list("Field", TODO_FIELD), list("Desk", TODO_DESK))) {
    out <- c(out, paste0('<tr><td style="padding:22px 28px 4px;"><div style="font-size:19px;font-weight:700;',
                         'color:#0E2A42;border-bottom:2px solid #0E2A42;padding-bottom:5px;">', half[[1]],
                         '</div></td></tr>'))
    quiet <- character(0)
    for (ty in half[[2]]) {
      rows <- work[work$type == ty, , drop = FALSE]
      name <- sentence_case(sub(" *\\(.*$", "", TODO_HEADINGS[[ty]]))
      if (nrow(rows) == 0) {
        quiet <- c(quiet, paste0("&#10003; ", html_escape(name), " &ndash; ", html_escape(TODO_CLEAR[[ty]])))
        next
      }
      trs <- vapply(seq_len(nrow(rows)), function(i) {
        urgent <- as.character(rows$severity[i]) == "high"
        lines <- strsplit(rows$issue[i], "\n", fixed = TRUE)[[1]]
        issue <- html_escape(lines[1])
        if (length(lines) > 1) {
          issue <- paste0(issue, '<div style="font-family:Consolas,Menlo,monospace;font-size:11px;color:#55606b;',
                          'white-space:pre;overflow-x:auto;margin-top:4px;">',
                          html_escape(paste(trimws(lines[-1], "right"), collapse = "\n")), '</div>')
        }
        whole <- ty %in% c("validation", "snapshot")
        paste0('<tr', if (urgent) ' style="background:#fdf1ea;"', '>',
               '<td width="14" style="padding:6px 0 6px 8px;color:#b5521b;font-weight:700;vertical-align:top;">',
               if (urgent) "!" else "", '</td>',
               if (whole) paste0('<td colspan="3" style="', cell, '">', issue, '</td>') else paste0(
                 '<td width="110" style="', cell, 'font-weight:600;vertical-align:top;">', html_escape(rows$station[i]), '</td>',
                 '<td width="150" style="', cell, 'color:#55606b;vertical-align:top;">',
                 html_escape(todo_device_label(rows, i, meta)), '</td>',
                 '<td style="', cell, 'vertical-align:top;">', issue, '</td>'),
               '</tr>')
      }, character(1))
      out <- c(out, paste0('<tr><td style="padding:12px 28px 0;"><div style="font-size:15px;font-weight:600;',
                           'color:#0E2A42;margin-bottom:6px;">', html_escape(name), '</div>',
                           '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;">',
                           paste(trs, collapse = ""), '</table></td></tr>'))
    }
    if (length(quiet)) {
      out <- c(out, paste0('<tr><td style="padding:14px 28px 0;font-size:14px;color:#2e7d4f;line-height:1.7;">',
                           paste(quiet, collapse = "<br>"), '</td></tr>'))
    }
  }
  if (nrow(errs) > 0) {
    out <- c(out, paste0('<tr><td style="padding:18px 28px 0;"><div style="font-size:15px;font-weight:600;color:#9b1f19;',
                         'margin-bottom:6px;">Could not check</div><div style="font-size:14px;line-height:1.6;">',
                         paste(html_escape(errs$issue), collapse = "<br>"), '</div></td></tr>'))
  }
  paste(out, collapse = "\n")
}


#' Where the job ran, for the outcome box
email_where <- function(release = Sys.getenv(RELEASE_ENV)) {
  place <- if (identical(Sys.getenv("GITHUB_ACTIONS"), "true")) "On GitHub Actions"
           else paste0("On ", Sys.info()[["nodename"]])
  paste0(place, if (nzchar(release)) paste0(", release ", release))
}


#' The email for a run that reached its end
#'
#' @param todo Data frame from get_network_todo(), or NULL if it could not be made
#' @param started,finished POSIXct
#' @param downloaded Data frame from zentra_download(), or NULL
#' @param problems Character. What went wrong without stopping the run
#' @return List: subject, html, text
weekly_email_ran <- function(todo, started, finished, downloaded = NULL, problems = character(0)) {
  local_t <- function(t) sub("^0", "", format(t, "%I:%M %p", tz = PROJECT_TZ))
  n <- if (is.null(todo)) NA else sum(todo$type != "error")
  got <- if (is.data.frame(downloaded) && "rows" %in% names(downloaded)) {
    paste0(nrow(downloaded), " logger", if (nrow(downloaded) != 1) "s", " asked · ",
           sum(downloaded$rows > 0, na.rm = TRUE), " with new readings · ",
           format(sum(downloaded$rows, na.rm = TRUE), big.mark = ","), " readings")
  } else "No download summary"
  detail <- c(paste0(email_where(), " · ", local_t(started), "–", local_t(finished)), got, problems)
  outcome <- if (length(problems)) "problems" else "ran"
  title <- if (length(problems)) "The weekly job ran, with problems" else "The weekly job ran"
  body <- if (is.null(todo)) '<tr><td style="padding:14px 28px 0;font-size:14px;">The to-do list could not be made this time.</td></tr>'
          else todo_html(todo)
  subject <- paste0("VI-FLO weekly, ", format(started, "%e %b", tz = PROJECT_TZ), " - ",
                    if (length(problems)) "ran with problems" else "ran",
                    if (!is.na(n)) paste0(", ", if (n == 0) "nothing needs attention"
                                          else paste0(n, " thing", if (n != 1) "s", " worth a look")))
  list(subject = trimws(gsub(" +", " ", subject)),
       html = email_page(started, outcome, title, detail, body,
                         "This email comes after every run of the weekly job. If Monday passes without one, the job did not run."),
       text = paste(c(title, detail, "", "Open the to-do list with print_network_todo()."), collapse = "\n"))
}


#' The email for a run that stopped
#'
#' @param error Character. Why it stopped
#' @param log Character. The job's last lines, if any
#' @param started POSIXct
#' @return List: subject, html, text
weekly_email_failed <- function(error, log = character(0), started = Sys.time()) {
  local_t <- function(t) sub("^0", "", format(t, "%I:%M %p", tz = PROJECT_TZ))
  detail <- c(paste0(email_where(), " · started ", local_t(started), ", stopped ", local_t(Sys.time())),
              "Run it again once the cause is fixed.")
  block <- function(title, inner, mono = FALSE) paste0(
    '<tr><td style="padding:16px 28px 0;"><div style="font-size:15px;font-weight:600;color:#0E2A42;margin-bottom:6px;">',
    title, '</div><div style="', if (mono) "font-family:Consolas,Menlo,monospace;font-size:12px;line-height:1.5;white-space:pre-wrap;color:#3c4a56;"
    else "font-size:14px;", 'background:#f5f6f8;border-radius:3px;padding:10px 12px;">', html_escape(inner), '</div></td></tr>')
  body <- paste0(block("The error", error),
                 if (length(log)) block("The last lines of the job's log", paste(log, collapse = "\n"), mono = TRUE) else "")
  list(subject = trimws(gsub(" +", " ", paste0("VI-FLO weekly, ", format(started, "%e %b", tz = PROJECT_TZ), " - FAILED"))),
       html = email_page(started, "failed", "The weekly job failed", detail, body,
                         "The to-do list is left out when the job fails, since it may be incomplete."),
       text = paste(c("The weekly job failed", detail, "", error, "", log), collapse = "\n"))
}


#' Sends a weekly email, saying so either way, never stopping the job
#'
#' @param mail List from weekly_email_ran() or weekly_email_failed()
#' @return Invisibly, TRUE if it was sent
send_weekly_email <- function(mail) {
  ok <- tryCatch(send_email(mail$subject, mail$html, mail$text),
                 error = function(e) structure(FALSE, problem = conditionMessage(e)))
  if (isTRUE(ok)) cat("  + emailed: ", mail$subject, "\n", sep = "")
  else cat("  ! the weekly email was not sent: ", attr(ok, "problem"), "\n", sep = "")
  invisible(isTRUE(ok))
}
