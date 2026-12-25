# Run from the study folder with the skill directory supplied by finish.py.
skill <- Sys.getenv("GSD_SKILL_DIR", "skill")
source(file.path(skill, "scripts", "gsd_lib.R"))
out <- Sys.getenv("GSD_OUT_DIR", "out")
r <- jsonlite::read_json(file.path(out, "gsd_results.json"), simplifyVector = TRUE)
stopifnot(identical(r$report_format, "survival-v1"))
h1 <- run_lrsim(r$spec, "H1", n_sim = r$n_sim)
h0 <- run_lrsim(r$spec, "H0", n_sim = r$n_sim)
checks <- verification_checks(r$spec, h1, h0, r$endpoints)
ver <- write_verification(checks, out, r$endpoints, h1$n_sim)
# Retain the exact inputs and derived results used for this verification.
snapshot <- jsonlite::read_json(file.path(out, "gsd_results.json"))
snapshot$verification <- NULL
ver$design <- snapshot
update_results(out, verification = ver)
if (!ver$all_pass) {
  print(checks[!checks$pass, ])
  stop("Simulation verification failed.")
}
