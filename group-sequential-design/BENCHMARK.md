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
