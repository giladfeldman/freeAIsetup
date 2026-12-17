# Setup check, R part: reads the AI's extraction and re-checks the reported test with statcheck.
suppressPackageStartupMessages({ library(readr); library(dplyr); library(statcheck) })
args <- commandArgs(trailingOnly = FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)])))
ext <- readr::read_csv(file.path(here, "out", "extract.csv"), show_col_types = FALSE)
# column names and field names without case or spaces; a file without the columns gets a plain message, not an
# R error about a missing object (production 2026-12-03, Mac: the R step failed on such a file)
names(ext) <- tolower(trimws(names(ext)))
if (!all(c("field", "value") %in% names(ext)))
  stop("R CHECK: the AI's extract.csv does not have the columns field,value,quote (its first line: ",
       paste(names(ext), collapse = ","), ")")
ext$field <- tolower(trimws(ext$field))
stat <- ext %>% filter(field == "test_statistic") %>% pull(value)
res <- statcheck::statcheck(stat, messages = FALSE)
if (is.null(res) || nrow(res) != 1) stop("R CHECK: statcheck could not read the test statistic: ", stat)
if (isTRUE(res$error)) stop("R CHECK: statcheck says the extracted test is inconsistent: ", stat)
cat(sprintf("R CHECK: OK (statcheck read '%s' and found it consistent)\n", stat))
writeLines("ok", file.path(here, "out", "r-ok.txt"))
