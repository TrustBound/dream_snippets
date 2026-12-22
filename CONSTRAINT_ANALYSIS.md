# Constraint Matrix Analysis

## What Each Package Requires

This table shows the version constraints each package places on shared dependencies.

| Package (version)        | dream_errors | gleam_stdlib | simplifile | tom | dream_test |
|--------------------------|--------------|--------------|------------|-----|------------|
| dream_errors (2.0.0)     | -            | >= 1.0.0     | -          | -   | -          |
| gleam_stdlib (1.0.5)     | -            | -            | -          | -   | -          |
| simplifile (2.4.0)       | -            | >= 0.34.0    | -          | -   | -          |
| tom (2.0.2)              | -            | >= 0.33.0    | -          | -   | -          |
| dream_test (3.1.0) [dev] | -            | >= 0.60.0    | -          | -   | -          |

## Bottleneck Analysis

These packages are forcing the highest minimum versions:

- **gleam_stdlib**: Minimum >= 1.0.0 (forced by: dream_errors)



## Interpretation

- If you want to support older versions of a dependency, you need to also
  support older versions of the packages that force it higher.
- Packages marked with `-` don't have a direct dependency on that column's package.
- Packages marked with `[dev]` are dev-dependencies.