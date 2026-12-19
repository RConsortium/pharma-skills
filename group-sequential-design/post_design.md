# Post-Design: What to Show the User When a Check Fails

`check_timing()` decides whether a timing check fails, and
`verification_checks()` decides pass or fail for the simulation. This file
covers only the judgment part: the options to present and how to word them.
Fill every bracket with numbers from `gsd_results.json`. When a check fails,
wait for the user's choice. Then either re-run the design with their adjustment
or record `timing_checks$user_accepted = TRUE` with their rationale.

Q15 (min follow-up) and Q16 (min gap) already cover data-preparation time. Do
not ask for a separate buffer.

## `ia_during_enrollment = TRUE`

Compute `min_if_past_enrollment()` first, then say:

> "IA1 is estimated at ~[X] months, but enrollment doesn't complete until ~[Y] months. The minimum [trigger endpoint] IF at IA1 to clear enrollment is **~[Z]%**. Releasing results during enrollment risks enrollment bias, analyzes an incomplete sample, and complicates operations.
> - A) **Raise the trigger IF** to at least ~[Z]%
> - B) **Increase the enrollment rate** so enrollment finishes sooner
> - C) **Require that the IA not occur before enrollment completes**
> - D) **Accept the current timing** (document the rationale)"

## `min_followup_met = FALSE`, or a `min_gap_pairs[].met = FALSE`

> "[Analysis] is ~[X] months after [enrollment end / the previous analysis], but you asked for at least [Q15/Q16] months. By the time the data is cleaned and locked, more events will have accrued than planned ([endpoint]: [planned] → ~[at X+lag]).
> - A) **Build in the lag**: set the trigger to the events expected at month [X+lag]
> - B) **Accept the mismatch**: the boundaries stay valid and the analysis is slightly conservative
> - C) **Use a different lag** (e.g. 4 or 6 months)"

## `operational_overlap = TRUE` (two analyses less than 6 months apart)

> "IA[i] (~[X] mo) and IA[j] (~[Y] mo) are only ~[Z] months apart, so the two data cuts would overlap.
> - A) **Merge them into one IA** at the later time (then apply the iteration guardrails: an endpoint that loses a look needs a power decision)
> - B) **Move one** to create at least 6 months of separation
> - C) **Accept** the operational challenge"

## `late_first_ia = TRUE` (IA1 more than 9 months after enrollment ends)

Present this only if all of the following hold:
- the IA1 trigger has initial alpha > 0;
- another hypothesis has more than 3 pp of power headroom;
- the checks above pass.

Compute both rows before presenting.

> "IA1 is at month [X], [gap] months after enrollment ends at month [Y]. The study is waiting for events before any interim look.
>
> | Scenario | [endpoint] α | [donor] α | IA1 events | IA1 timing | [endpoint] power | [donor] power |
> |---|---|---|---|---|---|---|
> | Current | [α] | [α_d] | [e] | Month [X] | [p]% | [p_d]% |
> | +0.005 to [endpoint] | [α+0.005] | [α_d−0.005] | [e'] | Month [X'] | [p']% | [p_d']% |
>
> - A) **Move alpha to the IA1 trigger** (table above)
> - B) **Increase N** by ~[ΔN]: IA1 moves ~[Δt] months earlier, with no change to the alpha split
> - C) **Accept** the current timing: it is statistically valid, and this is an operational observation"

This check is advisory. If the user keeps the design, proceed.

## Verification fails

A failed simulation check is never something the user waives. Find the cause
before changing anything. Common causes:
- a spec that does not match the design (ratio, prevalence, piecewise `S`, R);
- events at the wrong calendar time;
- H1 compared against the wrong power (with vs without futility).

Then fix the design or the spec and re-run. Do not widen the tolerances.
