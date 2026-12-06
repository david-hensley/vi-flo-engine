# Comparing a machine with Box, which box_check() does by hand since Box
# stopped. Given a state rather than running rclone, so nothing here reaches
# Box. The launcher's own check went in v2.12.

box_state <- function(here = 0, there = 0, differ = 0,
                      on_box = character(0), on_here = character(0),
                      differing = character(0)) {
  list(available = TRUE, missing_here = here, missing_there = there,
       differing = differ, files_on_box = on_box, files_here = on_here,
       files_differ = differing, reason = "")
}

test_that("box_differs reads a state as differing, in sync, or unknown", {
  expect_false(box_differs(box_state()))
  expect_true(box_differs(box_state(here = 3)))
  expect_true(is.na(box_differs(list(available = FALSE))))
  expect_true(is.na(box_differs(NULL)))
})

test_that("a downloaded file Box has but this machine lacks is a pull waiting, not a problem", {
  local_test_root()
  log <- read_table("download_log")
  absent <- log$filepath[!file.exists(file.path(Sys.getenv("VI_FLO_DATA_ROOT"), log$filepath))]
  skip_if(length(absent) == 0, "the fixture's download log names no absent file")

  out <- paste(capture.output(print_validation_line()), collapse = "\n")
  expect_match(out, "MISSING_ARCHIVED_FILE")

  # Every absent file on Box: a pull waiting, and no problem
  out <- paste(capture.output(print_validation_line(on_box = absent)), collapse = "\n")
  expect_false(grepl("MISSING_ARCHIVED_FILE", out))
  expect_match(out, paste0(length(absent), " downloaded files? the log names (is|are) on Box, not here yet"))

  # One of them on Box only: the rest are still missing everywhere
  if (length(absent) > 1) {
    out <- paste(capture.output(print_validation_line(on_box = absent[1])), collapse = "\n")
    expect_match(out, "MISSING_ARCHIVED_FILE")
    expect_match(out, "1 downloaded file the log names is on Box")
  }
})
