# Dependency test runs

Rangefinder tested `dream_snippets` 2.0.0 at [`955df628010d`](https://github.com/TrustBound/dream_snippets/commit/955df628010d382129772867976df08295ea65a3) on 2026-12-22 with Gleam 1.19.2. Each successful trial ran `gleam test` with the pinned versions in its resolved manifest.

Rangefinder 0.1.0 ran 22 test commands. Of these, 14 passed with the requested versions. The table records the test runs in order. A version outside the original range can appear in an exploratory trial. A failure during a build can come from another dependency in the same installation.

The [generated report](COMPATIBILITY_REPORT.md) counts available versions in its summary. The rows below count the actual test commands and resolved versions.

## Direct dependencies by trial

Each row records all direct Hex versions selected by the resolver. Bold versions were pinned for that trial. The combined minimum uses all pins.

| Trial | Result | dream_errors | gleam_stdlib | simplifile | tom | dream_test |
|---:|---|---|---|---|---|---|
| 1 | Passed | **2.0.0** | 1.3.2 | 2.7.0 | 2.1.0 | 3.1.0 |
| 2 | Failed | **1.0.0** | 1.3.2 | 2.7.0 | 2.1.0 | 3.1.0 |
| 3 | Passed | 2.0.0 | **1.0.5** | 2.7.0 | 2.1.0 | 3.1.0 |
| 4 | Passed | 2.0.0 | **1.0.0** | 2.7.0 | 2.1.0 | 3.1.0 |
| 5 | Passed | 2.0.0 | **1.3.2** | 2.7.0 | 2.1.0 | 3.1.0 |
| 6 | Passed | 2.0.0 | 1.3.2 | **2.4.0** | 2.1.0 | 3.1.0 |
| 7 | Failed | 2.0.0 | 1.3.2 | **1.6.0** | 2.1.0 | 3.1.0 |
| 8 | Passed | 2.0.0 | 1.3.2 | **2.1.0** | 2.1.0 | 3.1.0 |
| 9 | Failed | 2.0.0 | 1.3.2 | **1.7.0** | 2.1.0 | 3.1.0 |
| 10 | Timed out | 2.0.0 | 1.3.2 | **2.0.0** | 2.1.0 | 3.1.0 |
| 11 | Passed | 2.0.0 | 1.3.2 | **2.0.1** | 2.1.0 | 3.1.0 |
| 12 | Passed | 2.0.0 | 1.3.2 | **2.7.0** | 2.1.0 | 3.1.0 |
| 13 | Passed | 2.0.0 | 1.3.2 | 2.7.0 | **2.0.2** | 3.1.0 |
| 14 | Passed | 2.0.0 | 1.3.2 | 2.7.0 | **1.1.1** | 3.1.0 |
| 15 | Passed | 2.0.0 | 1.3.2 | 2.7.0 | **1.1.0** | 3.1.0 |
| 16 | Passed | 2.0.0 | 1.3.2 | 2.7.0 | **2.1.0** | 3.1.0 |
| 17 | Passed | 2.0.0 | 1.3.2 | 2.7.0 | 2.1.0 | **3.1.0** |
| 18 | Failed | 2.0.0 | 1.3.2 | 2.7.0 | 2.1.0 | **1.0.0** |
| 19 | Failed | 2.0.0 | 1.3.2 | 2.7.0 | 2.1.0 | **1.2.0** |
| 20 | Failed | 2.0.0 | 1.3.2 | 2.7.0 | 2.1.0 | **2.1.3** |
| 21 | Failed | 2.0.0 | 1.3.2 | 2.7.0 | 2.1.0 | **3.0.0** |
| 22 | Passed | **2.0.0** | **1.0.0** | **2.0.1** | **1.1.0** | **3.1.0** |

## Requests that did not reach the tests

These attempts give no test result for the requested version. A later successful test, if present, appears in the table above.

- simplifile 0.1.0 — Dependency resolution failed
- simplifile 1.1.0 — Dependency resolution failed
- tom 0.1.0 — Dependency resolution failed
- tom 1.0.1 — Dependency resolution failed
- dream_test 2.1.1 — Dependency resolution failed

## Ranges updated after the measurement

- `simplifile` changed from `>= 2.4.0 and < 3.0.0` to `>= 2.0.1 and < 3.0.0`.
- `tom` changed from `>= 2.0.2 and < 3.0.0` to `>= 1.1.0 and < 3.0.0`.

In the trial with `simplifile` 2.0.0, the command test for a missing badge timed out. That result leaves 2.0.0 unverified. The combined minimum trial passed all 452 tests and covered all 1,416 executable lines.

## Reproduction

Run `dream_rangefinder` with its standard configuration and `--include-dev-deps` on a clean checkout of the measured commit. Use the pinned versions in the table to reproduce a particular test. The available versions on Hex can change.

[Compatibility overview](COMPATIBILITY.md) · [Constraint matrix](CONSTRAINT_ANALYSIS.md)
