# Rscript group-sequential-design/tests/run_doc_snippets.R
# Executes every ```r block in the skill's markdown files, in order, one
# environment per file. A doc example that no longer runs fails here.
path <- sub('^--file=', '', grep('^--file=', commandArgs(FALSE), value = TRUE))
skill <- normalizePath(file.path(dirname(normalizePath(path)), '..'))
Sys.setenv(GSD_SKILL_DIR = skill)
options(gsd.n_sim_override = 300, warn = 1)
work <- tempfile('gsd_snippets_'); dir.create(work); setwd(work)  # doc blocks never write into the skill
files <- list.files(skill, pattern = '\\.md$', full.names = TRUE)
n <- 0
for (f in files) {
  md <- readLines(f, encoding = 'UTF-8')
  starts <- which(md == '```r')
  if (!length(starts)) next
  env <- new.env(parent = globalenv())
  for (s in starts) {
    e <- min(which(seq_along(md) > s & md == '```'))
    code <- md[(s + 1):(e - 1)]
    res <- tryCatch({ eval(parse(text = code), envir = env); NULL },
                    error = function(err) conditionMessage(err))
    if (!is.null(res)) stop(sprintf('%s:%d block failed: %s', basename(f), s + 1, res), call. = FALSE)
    n <- n + 1
  }
}
cat(sprintf('run_doc_snippets: PASS (%d blocks)\n', n))
