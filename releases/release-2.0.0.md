# Dream Snippets 2.0.0 Release Notes

**Release Date:** Unreleased

## Key Highlights

The library reports the rejected input when it cannot parse a version, path or heading. Applications can use Dream Errors 2 without losing a Git exit status or a filesystem reason.

## What's New

Projects can use `simplifile` from 2.0.1 and `tom` from 1.1.0. Both dependencies still require a version below 3.0.0. The [compatibility report](../COMPATIBILITY.md) lists the versions tested together.

Use `check_error_to_error` for project failures, `config_error_to_error` for settings and `git_error_to_error` for Git failures. In the check module use `reason_to_error` for a document problem. The three parser errors have their own conversions.

The command still reads the path in the badge. Set `tested_files` to include a folder such as `examples/inputs` when a file, command or output block links there. Gleam blocks can link directly to their tested source. Neither form requires moving an example into a particular directory.

## Removed

The library no longer exports the old names or returns a bare `Nil` for malformed public parser input.

## Testing

On a Mac13,1 running macOS 27.2.1, all 452 tests passed and covered all 1,416 executable source lines.

The suite checks the documented examples, reads an input from a configured folder outside the test tree and runs the command in a child VM so that the coverage gate includes its exit path. It also compares older release notes with the source at their original tags.

## Upgrading

Set the dependency to `>= 2.0.0 and < 3.0.0` and resolve packages. The command stays `gleam run -m dream_snippets`. No configuration change is required.

### Migration Guide

Update the imports, pipelines and function references in each calling module. The fields on `CheckContext` still describe the callbacks supplied by the caller.

| Module | 1.0.0 | 2.0.0 |
|---|---|---|
| `dream_snippets` | `check_project` | `validate_project` |
| `dream_snippets` | `describe_error` | `format_error` |
| `dream_snippets/check` | `release_notes_version` | `parse_release_notes_version` |
| `dream_snippets/check` | `check_changelog` | `validate_changelog` |
| `dream_snippets/check` | `changelog_section_name` | `parse_changelog_heading` |
| `dream_snippets/check` | `check_release_notes_template` | `validate_release_notes_template` |
| `dream_snippets/check` | `describe_problem` | `format_problem` |
| `dream_snippets/check` | `one_line` | `format_one_line` |
| `dream_snippets/check` | `repository_url` | `format_repository_url` |
| `dream_snippets/check` | `describe_reason` | `format_reason` |
| `dream_snippets/check` | `check_markdown` | `validate_markdown` |
| `dream_snippets/check` | `check_readme` | `validate_readme` |
| `dream_snippets/check` | `check_release_notes` | `validate_release_notes` |
| `dream_snippets/check` | `check_gleam_source` | `validate_gleam_source` |
| `dream_snippets/check` | `classify_fence` | `get_fence_kind` |
| `dream_snippets/check` | `release_requirement` | `format_release_requirement` |
| `dream_snippets/check` | `heading_anchors` | `get_heading_anchors` |
| `dream_snippets/check` | `heading_slug` | `format_heading_slug` |
| `dream_snippets/check` | `path_digest` | `get_path_digest` |
| `dream_snippets/check` | `looks_like_gleam` | `is_likely_gleam` |
| `dream_snippets/config` | `describe_error` | `format_error` |
| `dream_snippets/git` | `tag_exists` | `get_tag_status` |
| `dream_snippets/git` | `diff_from_tag` | `get_diff_from_tag` |
| `dream_snippets/git` | `diff_between_tags` | `get_diff_between_tags` |
| `dream_snippets/git` | `file_at_tag` | `load_file_at_tag` |
| `dream_snippets/git` | `describe_error` | `format_error` |

Replace `Error(Nil)` matches on `parse_release_version`, `parse_release_notes_version` and `parse_changelog_heading` with `Error(InvalidVersion(text))`, `Error(InvalidReleasePath(path))` and `Error(InvalidHeading(text))`, respectively. The error types are `VersionError`, `ReleasePathError` and `HeadingError`. Use `version_error_to_error`, `release_path_error_to_error` and `heading_error_to_error` for a common handler.

## Documentation

Read the [library guide](https://github.com/TrustBound/dream_snippets/blob/2.0.0/docs/guides/use-from-gleam.md) and [configuration reference](https://github.com/TrustBound/dream_snippets/blob/2.0.0/docs/guides/reference.md).

## Community

[Report a problem](https://github.com/TrustBound/dream_snippets/issues) or [ask a question](https://github.com/TrustBound/dream/discussions).
