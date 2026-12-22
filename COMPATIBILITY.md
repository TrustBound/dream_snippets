# Dependency compatibility

Rangefinder tested `dream_snippets` 2.0.0 at [`955df628010d`](https://github.com/TrustBound/dream_snippets/commit/955df628010d382129772867976df08295ea65a3) on 2026-12-22 with Gleam 1.19.2. Each successful trial ran `gleam test` with the pinned versions in its resolved manifest.

The lowest and highest columns show the tested endpoints. All listed lowest versions passed together. A declared range also allows versions between or beyond those samples. The tests cover the package with its development dependencies.

| Package | Use | Requirement | Lowest passed | Highest passed |
|---|---|---|---|---|
| `dream_errors` | Runtime | `>= 2.0.0 and < 3.0.0` | 2.0.0 | 2.0.0 |
| `gleam_stdlib` | Runtime | `>= 1.0.0 and < 2.0.0` | 1.0.0 | 1.3.2 |
| `simplifile` | Runtime | `>= 2.0.1 and < 3.0.0` | 2.0.1 | 2.7.0 |
| `tom` | Runtime | `>= 1.1.0 and < 3.0.0` | 1.1.0 | 2.1.0 |
| `dream_test` | Development | `>= 3.1.0 and < 4.0.0` | 3.1.0 | 3.1.0 |

See the [individual test runs](COMPATIBILITY_REPORT.md) and the [constraints from other packages](CONSTRAINT_ANALYSIS.md).
