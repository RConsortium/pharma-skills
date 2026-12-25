# ---- Multiplicity ------------------------------------------------------------

# Validates initial alpha and the transition matrix. Stops on:
#   - alpha that does not sum to total_alpha
#   - negative weights, nonzero diagonal, row sums > 1
#   - Rule 3 (step-down): alpha routed to a hypothesis that must already be
#     rejected for the sender to be testable (gate_prereqs).
validate_multiplicity <- function(alpha_initial, tm, total_alpha = 0.025,
                                  gate_prereqs = NULL) {
  h <- names(alpha_initial)
  if (!is.numeric(alpha_initial) || !length(h) || anyNA(h) || any(!nzchar(h)) || anyDuplicated(h))
    gsd_stop("alpha_initial must be a numeric vector with unique hypothesis names.")
  if (any(!is.finite(alpha_initial)) || any(alpha_initial < 0))
    gsd_stop("Initial alpha allocations must be finite and nonnegative.")
  if (!is.numeric(total_alpha) || length(total_alpha) != 1 || !is.finite(total_alpha) ||
      total_alpha <= 0 || total_alpha >= 1)
    gsd_stop("total_alpha must be strictly between 0 and 1.")
  if (!is.matrix(tm) || !is.numeric(tm) || any(dim(tm) != length(h)) || any(!is.finite(tm)))
    gsd_stop("Transition matrix must have finite weights and one row and column per hypothesis.")
  if (is.null(dimnames(tm))) dimnames(tm) <- list(h, h)
  if (!identical(rownames(tm), h) || !identical(colnames(tm), h))
    gsd_stop("validate_multiplicity: tm dimnames must match names(alpha_initial).")
  if (abs(sum(alpha_initial) - total_alpha) > 1e-10)
    gsd_stop(sprintf("Initial alpha sums to %.6g, not the total %.6g. Ask the user to correct the split.",
                     sum(alpha_initial), total_alpha))
  if (any(tm < 0)) gsd_stop("Transition weights must be >= 0.")
  if (any(diag(tm) != 0)) gsd_stop("Transition matrix diagonal must be 0.")
  if (any(rowSums(tm) > 1 + 1e-10)) gsd_stop("Transition matrix rows must sum to <= 1: ",
                                              paste(h[rowSums(tm) > 1 + 1e-10], collapse = ", "))
  if (length(gate_prereqs)) {
    gated <- names(gate_prereqs)
    if (!is.list(gate_prereqs) || is.null(gated) || anyDuplicated(gated) ||
        !all(gated %in% h) || !all(vapply(gate_prereqs, is.character, logical(1))) ||
        !all(unlist(gate_prereqs) %in% h))
      gsd_stop("gate_prereqs must be a named list of known hypotheses.")
    # A gate is bypassed if positive alpha can reach its recipient without
    # passing through each prerequisite, including via an indirect transfer.
    needs <- matrix(FALSE, length(h), length(h), dimnames = list(h, h))
    for (g in gated) needs[g, gate_prereqs[[g]]] <- TRUE
    for (via in h) needs <- needs | outer(needs[, via], needs[via, ], "&")
    if (any(diag(needs))) gsd_stop("Gate prerequisites cannot contain cycles.")
    if (any(needs & tm > 0)) gsd_stop("Rule 3: cannot transfer alpha back to a prerequisite.")
    for (required in h[colSums(needs) > 0]) {
      reached <- setdiff(h[alpha_initial > 0], required)
      repeat {
        next_h <- h[colSums(tm[reached, , drop = FALSE] > 0) > 0]
        added <- setdiff(next_h, c(reached, required))
        if (!length(added)) break
        reached <- c(reached, added)
      }
      leak <- intersect(reached, h[needs[, required]])
      if (length(leak))
        gsd_stop("Alpha can reach ", paste(leak, collapse = ", "), " before ", required, ".")
    }
  }
  invisible(TRUE)
}

# Multiplicity diagram with the actual initial alpha on each node.
plot_multiplicity <- function(alpha_initial, tm, path, hyp_names = names(alpha_initial),
                              layout = NULL, width = NULL, height = NULL,
                              total_alpha = sum(alpha_initial), gate_prereqs = NULL) {
  suppressPackageStartupMessages(library(graphicalMCP))
  validate_multiplicity(alpha_initial, tm, total_alpha, gate_prereqs)
  g <- graph_create(hypotheses = unname(alpha_initial), transitions = unname(tm),
                    hyp_names = hyp_names)
  n <- length(alpha_initial)
  if (is.null(width))  width  <- c(8, 8, 7, 10)[min(n, 4)] + 2 * (n >= 6)
  if (is.null(height)) height <- c(4, 4, 5, 8)[min(n, 4)] + 1 * (n >= 6)
  labels <- paste0(hyp_names, "\n", format(unname(alpha_initial), scientific = FALSE, drop0trailing = TRUE))
  png(path, width = width, height = height, units = "in", res = 300)
  on.exit(dev.off())
  args <- list(g, vertex.size = 40, vertex.label = labels, vertex.label.cex = 1.2,
               edge.label.cex = 1.1, edge.arrow.size = 1.2, eps = 0.001, precision = 4)
  if (!is.null(layout)) args$layout <- layout
  do.call(plot, args)
  invisible(path)
}
