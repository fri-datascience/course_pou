# Single build entry point for  GitHub Actions and local builds.
#
# Usage (from any directory):
#   Rscript exercise-handbook/build.R [latest|dev] [outdir] [--chapter=<chapters>]
#
#   latest  (default) normal build
#   dev     adds a "development version" banner and a noindex meta tag
#   outdir  output directory, relative to the current directory
#           (default: docs/ next to this script, as in _bookdown.yml;
#           _preview/ next to this script with --chapter)
#   --chapter=<chapters>
#           render only these chapters (plus index.Rmd), for quick previews.
#           Comma-separated chapter numbers or parts of file names, e.g.
#           --chapter=11, --chapter=11,13 or --chapter=bootstrap.
#           Cross-references to other chapters do not resolve, and numbering
#           starts at 1. Also accepted as two arguments: --chapter 11
#
# Install dependencies first (from the repository root or this directory):
#   Rscript -e 'renv::restore()'

# Directory of this script, so the book renders no matter where it is called from.
file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
book_dir <- if (length(file_arg)) dirname(normalizePath(sub("^--file=", "", file_arg[[1]]))) else getwd()

args <- commandArgs(trailingOnly = TRUE)

# Take --chapter=x (or --chapter x) out of args, leaving the positional ones.
chapters <- NULL
i <- grep("^--chapter(=|$)", args)
if (length(i) > 1) stop("give --chapter only once, e.g. --chapter=11,13")
if (length(i) == 1) {
  if (args[[i]] == "--chapter") {
    if (i == length(args)) stop("--chapter needs a value, e.g. --chapter=11")
    chapters <- args[[i + 1]]
    args     <- args[-c(i, i + 1)]
  } else {
    chapters <- sub("^--chapter=", "", args[[i]])
    args     <- args[-i]
  }
  chapters <- trimws(strsplit(chapters, ",")[[1]])
  chapters <- chapters[nzchar(chapters)]
  if (!length(chapters)) stop("--chapter needs a value, e.g. --chapter=11")
}
if (length(args) > 2) stop("unexpected arguments: ", paste(args[-(1:2)], collapse = " "))

channel <- if (length(args) >= 1) args[[1]] else "latest"
outdir  <- if (length(args) >= 2) args[[2]] else
  file.path(book_dir, if (is.null(chapters)) "docs" else "_preview")
# Make outdir absolute before changing directory. normalizePath() alone is not
# enough: on Linux it returns non-existent paths unchanged (still relative).
if (!grepl("^(/|[A-Za-z]:[/\\\\]|~)", outdir)) outdir <- file.path(getwd(), outdir)
outdir  <- normalizePath(outdir, mustWork = FALSE)

setwd(book_dir)

# Use the renv project library (renv.lock), unless an .Rprofile already did.
# CI sets RENV_ACTIVATE_PROJECT=FALSE, and its image has the packages installed.
if (!"renv" %in% loadedNamespaces() && file.exists("renv/activate.R")) {
  source("renv/activate.R")
}

if (!channel %in% c("latest", "dev")) {
  stop("channel must be 'latest' or 'dev', got: ", channel)
}

output_options <- list()
if (channel == "dev") {
  # This replaces `includes` from _output.yml, so repeat its after_body here.
  output_options$includes <- list(
    in_header   = "_dev/head.html",
    before_body = "_dev/banner.html",
    after_body  = "_includes/fold.html"
  )
}

# With --chapter, render from a copy of _bookdown.yml that lists only index.Rmd
# and the chosen chapters. (bookdown's own preview_chapter() does not help here:
# with new_session: no it still knits every file in rmd_files.)
config_file <- "_bookdown.yml"
if (!is.null(chapters)) {
  cfg   <- yaml::read_yaml(config_file)
  files <- unlist(cfg$rmd_files)
  index <- files[basename(files) == "index.Rmd"]
  pool  <- setdiff(files, index)
  picked <- character()
  for (ch in chapters) {
    hit <- if (grepl("^[0-9]+$", ch)) {
      pool[grepl(sprintf("^0*%d-", as.integer(ch)), basename(pool))]
    } else {
      pool[grepl(ch, basename(pool), ignore.case = TRUE)]
    }
    if (!length(hit)) stop("no file in rmd_files of _bookdown.yml matches --chapter value '", ch, "'")
    picked <- c(picked, hit)
  }
  # Keep the book's order, whatever order the chapters were given in.
  cfg$rmd_files <- as.list(c(index, files[files %in% picked]))
  config_file   <- "_preview_bookdown.yml"
  yaml::write_yaml(cfg, config_file)
  message("Rendering only: ", paste(unlist(cfg$rmd_files), collapse = ", "))
}

# Clean build, so local output matches CI.
unlink(outdir, recursive = TRUE)

tryCatch(
  bookdown::render_book(
    "index.Rmd",
    output_format  = "bookdown::gitbook",
    output_dir     = outdir,
    output_options = output_options,
    envir          = new.env(),
    config_file    = config_file
  ),
  # Remove the temporary config even if rendering fails.
  finally = if (config_file != "_bookdown.yml") unlink(config_file)
)

# Serve files as-is on GitHub Pages (no Jekyll processing).
file.create(file.path(outdir, ".nojekyll"))

message("Built '", channel, "' version",
        if (!is.null(chapters)) paste0(" (chapters: ", paste(chapters, collapse = ", "), ")"),
        " into ", normalizePath(outdir))
