# MetaScience setup (Windows): keep R's packages in a folder whose name has plain letters only.
# Problem it solves: on a Windows account whose name has non-English letters (for example a Chinese name on a
# Windows set to a Western language), R's own package folder sits under that name, and pandoc cannot read such a
# folder name: R Markdown (RStudio's Knit) stops with "recoverEncode: invalid argument (cannot encode character)"
# (measured 2026-12-10, R 4.6.1, code page 1252; the same packages in a plain-letter folder work).
# Fix: one line in this account's ~/.Renviron puts a plain-letter folder of this account first, and keeps the old
# folder second, so packages installed there before still load. Nothing changes when R's folder already has plain
# letters, or when the student set R_LIBS_USER themself. Safe to run again.
# Usage: Rscript fix_rlib.R <plain-letter folder of this account> [own]
#   own = R_LIBS_USER was set outside R (an environment variable): left alone.
args <- commandArgs(TRUE)
root <- if (length(args)) args[1] else ""
marker <- "# MetaScience setup: R packages in a plain-letter folder (pandoc cannot read folder names with non-English letters)"
ver <- paste(R.version$major, strsplit(R.version$minor, ".", fixed = TRUE)[[1]][1], sep = ".")
cur <- gsub("\\\\", "/", strsplit(Sys.getenv("R_LIBS_USER"), ";", fixed = TRUE)[[1]][1])
f <- path.expand("~/.Renviron")
old <- if (file.exists(f)) readLines(f, warn = FALSE, encoding = "UTF-8") else character()
if (any(old == marker)) { cat("OK already set in", f, "\n"); quit(status = 0) }
if (!grepl("[^ -~]", cur)) { cat("OK plain letters:", cur, "\n"); quit(status = 0) }
if (length(args) > 1 && args[2] == "own") { cat("SKIP R_LIBS_USER is the student's own setting\n"); quit(status = 0) }
if (any(grepl("^\\s*R_LIBS_USER\\s*=", old))) { cat("SKIP the student's own R_LIBS_USER line in", f, "\n"); quit(status = 0) }
if (!nzchar(root) || grepl("[^ -~]", root)) { cat("FAIL no plain-letter folder was given\n"); quit(status = 1) }
new <- paste0(gsub("\\\\", "/", sub("[\\\\/]+$", "", root)), "/R/win-library/%v")
oldlib <- sub(paste0("/", gsub(".", "\\.", ver, fixed = TRUE), "$"), "/%v", cur)
dir.create(sub("%v", ver, new, fixed = TRUE), recursive = TRUE, showWarnings = FALSE)
if (!dir.exists(sub("%v", ver, new, fixed = TRUE))) { cat("FAIL could not make the folder", sub("%v", ver, new, fixed = TRUE), "\n"); quit(status = 1) }
if (file.exists(f)) file.copy(f, paste0(f, ".metascience-backup"), overwrite = TRUE)
con <- file(f, open = "w", encoding = "UTF-8")
writeLines(c(old, "", marker, sprintf('R_LIBS_USER="%s;%s"', new, oldlib)), con)
close(con)
cat("FIXED R packages now go to ", sub("%v", ver, new, fixed = TRUE), " (line added to ", f, ")\n", sep = "")
