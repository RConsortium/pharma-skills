#!/usr/bin/env Rscript
# Heuristic reviewability scan of an R submission package (base R only).
# Usage: Rscript scan_submission.R <package_dir>
# Mirrors scan_submission.py (same rules and output). Hits are candidates for
# manual confirmation, not verdicts.

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1 || !dir.exists(args[1])) {
  stop("usage: Rscript scan_submission.R <package_dir>", call. = FALSE)
}
root <- normalizePath(args[1])

rules <- list(
  list("E1", "Blocker", "Absolute/OS-specific path",
       "[\"'](/(home|mnt|opt|usr|data|projects?|net|nas|u[0-9]*|Users)/|[A-Za-z]:[\\\\/]|(\\\\\\\\){1,2}[A-Za-z0-9._-]+\\\\|~/)"),
  list("E2", "Major", "Shell/OS-specific call or /tmp",
       "\\bsystem2?\\s*\\(|\\bshell\\s*\\(|[\"']/tmp\\b"),
  list("D1", "Major", "Environment variable / option dependency",
       "\\bSys\\.getenv\\s*\\(|\\bSys\\.setenv\\s*\\(|\\.Renviron|\\.Rprofile"),
  list("D2", "Major", "Workspace state (load/attach/rm all)",
       "\\battach\\s*\\(|\\bload\\s*\\(|\\brm\\s*\\(\\s*list\\s*=\\s*ls\\s*\\("),
  list("D3", "Major", "Interactive/manual step",
       "\\bfile\\.choose\\s*\\(|\\breadline\\s*\\(|\\bmenu\\s*\\(|\\bView\\s*\\(|\\bbrowser\\s*\\("),
  list("D4", "Major", "Install or setwd inside script",
       "\\binstall\\.packages\\s*\\(|\\b(devtools|remotes|pak)::install\\w*\\s*\\(|\\bsetwd\\s*\\("),
  list("F2", "Minor", "source() call (check chain depth / dynamic args)",
       "\\bsource\\s*\\("),
  list("F2", "Major", "Dynamic source() path",
       "\\bsource\\s*\\(\\s*(paste0?|file\\.path|sprintf)\\s*\\(")
)
base_pkgs <- c("base", "stats", "utils", "graphics", "grDevices", "methods",
               "datasets", "tools", "parallel", "grid", "splines", "stats4", "compiler")

strip_comment <- function(line, mask = FALSE) {
  chars <- strsplit(line, "")[[1]]
  q <- ""
  escaped <- FALSE
  for (i in seq_along(chars)) {
    ch <- chars[i]
    if (nzchar(q)) {
      if (escaped) escaped <- FALSE
      else if (ch == "\\") escaped <- TRUE
      else if (ch == q) q <- ""
      if (mask && nzchar(q)) chars[i] <- " "
    } else if (ch %in% c("\"", "'")) {
      q <- ch
    } else if (ch == "#") {
      return(paste(chars[seq_len(i - 1)], collapse = ""))
    }
  }
  paste(chars, collapse = "")
}

# What follows the parameter list of the first function(...) on a line:
# "brace" (body opens with { or params continue), "pending" (nothing follows), "expr" (unbraced body).
body_kind <- function(code) {
  m <- regexpr("function\\s*\\(", code, perl = TRUE)
  chars <- strsplit(code, "")[[1]]
  level <- 1
  for (j in seq(m + attr(m, "match.length"), length(chars))) {
    if (j > length(chars)) break
    if (chars[j] == "(") level <- level + 1
    else if (chars[j] == ")") {
      level <- level - 1
      if (level == 0) {
        rest <- trimws(paste(chars[seq_len(length(chars) - j) + j], collapse = ""))
        return(if (startsWith(rest, "{")) "brace" else if (!nzchar(rest)) "pending" else "expr")
      }
    }
  }
  "brace"
}

findings <- list()
add <- function(id, sev, desc, file, line, text) {
  findings[[length(findings) + 1]] <<- list(id = id, sev = sev, desc = desc,
                                            file = file, line = line, text = text)
}

all_files <- list.files(root, recursive = TRUE, all.files = TRUE, full.names = TRUE)
rel_all <- substring(all_files, nchar(root) + 2)
keep <- !grepl("(^|/)(\\.git|renv|\\.Rproj\\.user|node_modules)/", rel_all)
all_files <- all_files[keep]; rel_all <- rel_all[keep]
is_r <- grepl("\\.(r|rmd|qmd|rnw)$", all_files, ignore.case = TRUE)
names_lc <- tolower(basename(all_files))

pkgs <- character()
for (k in which(is_r)) {
  rel <- rel_all[k]
  lines <- tryCatch(readLines(all_files[k], warn = FALSE, encoding = "UTF-8"),
                    error = function(e) stop(sprintf("Cannot scan %s: %s", rel, conditionMessage(e)), call. = FALSE))
  lines <- iconv(lines, "UTF-8", "UTF-8", sub = "?")
  if (length(lines) > 1000) add("F3", "Minor", sprintf("Long file (%d lines)", length(lines)), rel, 1, "")
  depth <- 0; stack <- integer(); pending <- FALSE
  for (n in seq_along(lines)) {
    raw <- lines[n]; line <- strip_comment(raw)
    for (r in rules) {
      if (grepl(r[[4]], line, perl = TRUE)) add(r[[1]], r[[2]], r[[3]], rel, n, trimws(raw))
    }
    m <- regmatches(line, gregexpr("\\b(library|require|requireNamespace)\\s*\\(\\s*(package\\s*=\\s*)?[\"']?[A-Za-z][A-Za-z0-9._]*", line, perl = TRUE))[[1]]
    pkgs <- c(pkgs, sub(".*\\(\\s*(package\\s*=\\s*)?[\"']?", "", m))
    m <- regmatches(line, gregexpr("\\b[A-Za-z][A-Za-z0-9._]*:::?[A-Za-z_.]", line, perl = TRUE))[[1]]
    pkgs <- c(pkgs, sub(":.*", "", m))
    # nested function definitions (brace-depth heuristic; strings masked, unbraced bodies skipped)
    code <- strip_comment(raw, mask = TRUE)
    if (pending && nzchar(trimws(code))) {
      if (startsWith(trimws(code), "{")) stack <- c(stack, depth + 1)
      pending <- FALSE
    }
    if (grepl("(<-|=)\\s*function\\s*\\(", code, perl = TRUE)) {
      if (length(stack) > 0) add("F3", "Major", "Function defined inside a function", rel, n, trimws(raw))
      kind <- body_kind(code)
      if (kind == "brace") stack <- c(stack, depth + 1)
      else if (kind == "pending") pending <- TRUE
    }
    for (ch in strsplit(code, "")[[1]]) {
      if (ch == "{") depth <- depth + 1
      else if (ch == "}") {
        depth <- depth - 1
        while (length(stack) > 0 && depth < stack[length(stack)]) stack <- stack[-length(stack)]
      }
    }
  }
}

# drop plain source() hit where a dynamic-source hit exists on the same line
dyn <- vapply(findings, function(f) if (f$desc == "Dynamic source() path") paste(f$file, f$line) else NA_character_, "")
dyn <- dyn[!is.na(dyn)]
findings <- Filter(function(f) !(startsWith(f$desc, "source() call") && paste(f$file, f$line) %in% dyn), findings)

pkgs <- sort(setdiff(unique(pkgs), base_pkgs))
env <- list(
  "renv.lock" = "renv.lock" %in% names_lc,
  "DESCRIPTION" = "description" %in% names_lc,
  "sessionInfo/package list" = any(grepl("sessioninfo|session_info|packages", names_lc)),
  "README" = any(startsWith(names_lc, "readme")),
  "entry point (run_all/main/master)" = any(grepl("^(run[_-]?all|main|master|run|00[_-]?run)\\.r$", names_lc)),
  ".Rprofile/.Renviron in package" = any(c(".rprofile", ".renviron") %in% names_lc),
  "R files found" = sum(is_r)
)
if (!env[["renv.lock"]] && !env[["sessionInfo/package list"]])
  add("B1", "Blocker", "No renv.lock or package/version record found", ".", 0, "")
if (!env[["entry point (run_all/main/master)"]] && !env[["README"]])
  add("F1", "Major", "No obvious entry point or README", ".", 0, "")
if (env[[".Rprofile/.Renviron in package"]])
  add("D1", "Major", "Startup file in package: confirm documented", ".", 0, "")

cat(sprintf("Package: %s\n\nPackage-level signals:\n", args[1]))
for (k in names(env)) cat(sprintf("  %s: %s\n", k, format(env[[k]])))
cat(sprintf("\nPackages referenced (%d), compare against lock file / CRAN:\n  %s\n",
            length(pkgs), paste(pkgs, collapse = ", ")))
cat(sprintf("\nCandidate findings (%d) -- confirm each manually:\n", length(findings)))
ord <- c(Blocker = 0, Major = 1, Minor = 2)
if (length(findings)) {
  o <- order(vapply(findings, function(f) ord[[f$sev]], 0),
             vapply(findings, function(f) f$file, ""),
             vapply(findings, function(f) as.numeric(f$line), 0))
  for (f in findings[o])
    cat(sprintf("  [%s] %s %s -- %s:%s  %s\n", f$sev, f$id, f$desc, f$file, f$line, substr(f$text, 1, 100)))
}
