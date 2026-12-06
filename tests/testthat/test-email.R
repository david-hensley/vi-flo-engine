# The weekly email: who it goes to, what it says, and that no test can send it.

test_that("recipients are semicolon-separated, and nothing is sent from a test", {
  withr::local_envvar(VI_FLO_EMAIL_TO = " a@x.org; b@y.org ;", CLOUDFLARE_EMAIL_TOKEN = "t",
                      CLOUDFLARE_ACCOUNT_ID = "id")
  expect_equal(email_recipients(), c("a@x.org", "b@y.org"))
  sent <- send_email("s", "<p>h</p>", "t")
  expect_false(sent)
  expect_match(attr(sent, "problem"), "viflo.offline")
})

test_that("a run that ran: the outcome, the to-do by section, the clear ones collapsed", {
  local_test_root()
  todo <- data.frame(station = c("zzu_weather", "uvi_weather", ""), device = c("z6-13368", "z6-90001", NA),
                     severity = factor(c("high", "low", "medium"), levels = c("high", "medium", "low", "error")),
                     issue = c("no readings for 9 days", "metadata <old> & stale", "check\n  a b\n  1 2"),
                     type = factor(c("reporting", "metadata review", "validation"), levels = c(TODO_FIELD, TODO_DESK, "error")),
                     stringsAsFactors = FALSE)
  t0 <- as.POSIXct("2026-12-07 11:02:00", tz = "UTC")
  dl <- data.frame(device = c("a", "b"), rows = c(96L, 0L))
  m <- weekly_email_ran(todo, t0, t0 + 1800, downloaded = dl)
  expect_equal(m$subject, "VI-FLO weekly, 7 Dec - ran, 3 things worth a look")
  expect_match(m$html, "The weekly job ran")
  expect_match(m$html, "2 loggers asked · 1 with new readings · 96 readings")
  expect_match(m$html, "Not reporting")
  expect_match(m$html, "&#10003; Battery &ndash; no low batteries")
  expect_match(m$html, "metadata &lt;old&gt; &amp; stale")
  expect_match(m$html, "#fdf1ea")                                  # the urgent row tinted

  p <- weekly_email_ran(todo, t0, t0 + 1800, problems = "Product 2 was not brought up to date")
  expect_match(p$subject, "ran with problems")
  expect_match(p$html, "with problems")
})

test_that("a run that failed: the error and the log's last lines, no to-do", {
  m <- weekly_email_failed("download failed: 401", c("07:08 fetching", "X download failed: 401"),
                           started = as.POSIXct("2026-12-07 11:02:00", tz = "UTC"))
  expect_equal(m$subject, "VI-FLO weekly, 7 Dec - FAILED")
  expect_match(m$html, "The weekly job failed")
  expect_match(m$html, "07:08 fetching")
  expect_false(grepl("Field", m$html))
})

test_that("on GitHub's runner the machine is named for what it is", {
  withr::local_envvar(GITHUB_ACTIONS = "true")
  expect_equal(machine_name(), "GitHub Actions")
  expect_match(email_where(release = "v2.12.0"), "^On GitHub Actions, release v2.12.0$")
})
