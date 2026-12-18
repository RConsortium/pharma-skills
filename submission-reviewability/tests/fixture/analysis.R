library(package = dplyr)
unc <- "\\\\srv\\share\\data.csv"            # E1: UNC path
msg <- "say \" # not a comment"; x <- read.csv("/home/u/a.csv")  # E1: after escaped quote
