# Benchmark: slim skill vs upstream skill vs no skill

Three-arm comparison on `[benchmark][group-sequential-design]` issues from
[RConsortium/pharma-skills](https://github.com/RConsortium/pharma-skills/issues?q=label%3Abenchmark),
graded with [TrialDesignBench](https://pypi.org/project/trialdesignbench/) 1.7.2.

## Leaderboard

| Rank | Arm | Reward | Content score | Zeroed attempts | Min / attempt | $ / attempt |
|---|---|---|---|---|---|---|
| 1 | Upstream `group-sequential-design` (pharma-skills `4bd5632`) | **0.874** | 0.957 | 1 / 12 | 9.0 | 0.27 |
| 2 | Slim `group-sequential-design` (this branch, 71-line SKILL.md) | **0.861** | 0.940 | 1 / 12 | 13.9 | 0.33 |
| 3 | No skill | **0.767** | 0.931 | 2 / 12 | 9.3 | 0.17 |

- **Reward**: the official TrialDesignBench score, i.e. the mean question score. An attempt scores 0 if it fails a blocking check (for example, it edits the answer template).
- **Content score**: the judge's rubric score alone, with the blocking checks ignored.
- **Cost**: the agent's token cost at API list prices, from Claude Code's final cumulative `total_cost_usd`. Harbor's recorded cost is not used, because it misses the extra turns an agent takes after waiting on background jobs. Judge cost is not included.

## Reward by case

Each cell is the mean of 2 attempts.

| Issue | Topic | Upstream | Slim | No skill |
|---|---|---|---|---|
| [#22](https://github.com/RConsortium/pharma-skills/issues/22) | Co-primary PFS and OS | 0.954 | 0.875 | 0.921 |
| [#107](https://github.com/RConsortium/pharma-skills/issues/107) | Two nested biomarker subpopulations | 0.914 | 0.924 | 0.847 |
| [#109](https://github.com/RConsortium/pharma-skills/issues/109) | PFS, 2 interim analyses with OBF spending | 1.000 | 1.000 | 0.967 |
| [#113](https://github.com/RConsortium/pharma-skills/issues/113) | ctDNA-guided trial, delayed randomized accrual | 0.926 | 0.914 | 0.926 |
| [#139](https://github.com/RConsortium/pharma-skills/issues/139) | Four-arm superiority, dose and component contribution | 0.462 ⚠ | 0.455 ⚠ | 0.439 ⚠ |
| [#169](https://github.com/RConsortium/pharma-skills/issues/169) | Platform trial with shared control arm | 0.986 | 1.000 | 0.500 ⚠ |
| **Mean** | | **0.874** | **0.861** | **0.767** |

⚠ = 1 of the 2 attempts scored 0 on a blocking check, because the agent edited the answer template.

## Content score by case (blocking checks ignored)

| Issue | Upstream | Slim | No skill |
|---|---|---|---|
| #22 | 0.954 | 0.875 | 0.921 |
| #107 | 0.914 | 0.924 | 0.847 |
| #109 | 1.000 | 1.000 | 0.967 |
| #113 | 0.926 | 0.914 | 0.926 |
| #139 | 0.962 | 0.925 | 0.928 |
| #169 | 0.986 | 1.000 | 1.000 |
| **Mean** | **0.957** | **0.940** | **0.931** |

## Takeaways

- Both skills beat no skill on reward by about 0.1. Most of that gap comes from no-skill attempts that edited the answer template and were zeroed.
- On content alone, the arms are within 0.025 of each other.
- The slim skill costs about 25% more per attempt than upstream ($0.33 vs $0.27) and takes about 50% longer, even though its SKILL.md is about a tenth the size. It takes about twice as many agent turns (more R runs and more waiting on background simulations), and every turn re-reads the whole conversation.
- Either skill helps most on #107 (nested populations). The slim skill trails on #22 (co-primary PFS/OS).

## Cost analysis: why the slim skill costs more

The slim skill's text is cheap: its `SKILL.md` is about 1.2k tokens against about 13.5k for upstream, and either is read once and then served from the prompt cache. What costs money is how long the agent works after reading it.

**Where the tokens go (mean per attempt, 6 cases × 2 attempts):**

| | Upstream | Slim | No skill |
|---|---|---|---|
| Skill size | 54 KB | 4.7 KB | — |
| Agent turns with tool calls | 16.8 | **31.1** | 13.1 |
| R script runs | 10.6 | **17.9** | 8.3 |
| Waits on background jobs (Monitor) | 0.2 | **3.6** | 0.3 |
| Cache-read tokens (prefill) | 1.68M | **3.28M** | 1.17M |
| Cache-write + new input tokens (prefill) | 128k | 130k | 102k |
| Output tokens, including thinking (decode) | 95k | 106k | 88k |
| **Cost** | **$0.27** | **$0.33** | **$0.17** |

**How each token type is priced (Haiku 5.5 list prices per 1M tokens, prompts ≤100K):**

| Token type | Phase | Price | Share of slim's bill* |
|---|---|---|---|
| Output, including thinking | decode | $0.50 | ~47% |
| Cache write (1-hour cache, ~2× input) | prefill | ~$0.20 | ~23% |
| Uncached input | prefill | $0.10 | ~0% |
| Cache read (~0.1× input) | prefill | ~$0.01 | ~29% |

\*Shares are computed from token counts at these list prices, not from per-request billing records. Prompts over 100K tokens are billed at 5× these rates ($0.50 input, $2.50 output). Long agent sessions cross that line on later turns, which is why actual costs are 2–3× what the base rates alone give.

**What this means:**

- Per token, decode (output) is the most expensive: 5× input and about 50× a cache read. Output is the largest single part of every arm's bill, about half.
- Slim's extra cost over upstream is mostly **prefill**. It makes about 1.6M more cache reads per attempt (about 73% of the extra cost at base rates) and only about 11k more output tokens.
- The cause is turn count. The slim skill gives guidance but no ready-made code, so the agent writes and re-runs R by trial and error (18 runs against 11) and more often backgrounds simulations and waits on them. Each extra turn re-reads the whole conversation, and the longer conversation pushes more turns past 100K tokens, where every token costs 5×.
- Upstream's long skill costs more to read once but saves turns, so it finishes cheaper overall.

**How cost was measured:** Claude Code's own cumulative `total_cost_usd` at the end of the session. Harbor 0.23 records only the cost at the agent's first stop, which undercounts sessions that resume after a background job. For example, one slim attempt on #107 cost $0.74, but Harbor recorded $0.33.

## Setup

| Item | Value |
|---|---|
| Agent | Claude Code 2.1.322, `claude-haiku-5-5`, effort high |
| Harness | Harbor 0.23.0, one Docker container per trial (R 4.6.1, CRAN snapshot 2026-09-27) |
| Skill isolation | Each arm sees only its own skill. The image's bundled skills are not registered. |
| Judge | `claude-opus-5-5`, TrialDesignBench 1.7.2 judge prompt |
| Scoring | High 3 / Medium 2 / Low 1 criterion weights; reward = mean question score |
| Cases | 6 issues × 2 attempts × 3 arms = 36 trials |

## Caveats

- Small sample: 6 cases and 2 attempts per arm, so differences under about 0.05 are within noise.
- The answer keys were re-derived and checked in R before the runs. They are not published, to avoid contaminating the benchmark.
- The upstream skill is pinned at pharma-skills `4bd5632`. The slim skill is this branch's `SKILL.md`, unchanged apart from its `name:`.
