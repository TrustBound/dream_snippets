//// Tests for the `dream_snippets` entry module, which checks the files of
//// a real project. Each test writes a small project under
//// `build/fixtures/`.

import dream_snippets.{
  InvalidConfig, ListFailed, MissingRoot, Output, ReadFailed, format_error, main,
  output, validate_project,
}
import dream_snippets/check.{get_path_digest}
import dream_snippets/config.{VersionNotFound}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{type UnitNode, describe, group, it}
import dream_test/vm.{Halted, new, run}
import fixtures/project.{commit_and_tag, write_project}
import gleam/list.{map}
import gleam/result
import gleam/string.{replace}
import simplifile.{Eacces, Enoent, Enotdir, set_permissions_octal, write}

const project_toml =
  "name = \"app\"
version = \"1.1.0\"
repository = { type = \"github\", user = \"me\", repo = \"app\" }

[tools.dream_snippets]
checked_from_version = \"1.1.0\"
"

const snippet_badge_end =
  "\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a>"

const guide_badge_end =
  "\"><img align=\"right\" alt=\"Guide: Hello guide\" title=\"Guide: Hello guide\" src=\"https://img.shields.io/badge/%F0%9F%93%96_read-guide-blue.svg?style=flat-square\"></a>"

const diff_badge_end =
  "\"><img align=\"right\" alt=\"Tested diff\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-diff-lightgreen.svg?style=flat-square\"></a>"

/// Release notes of app 1.1.0 that follow the release notes template.
const release_notes =
  "# app 1.1.0 Release Notes

**Release Date:** 2026-11-20

## Key Highlights

## What's New

## Testing

## Upgrading

### Migration Guide

## Documentation

## Community
"

const old_app = "pub fn name() {\n  \"old\"\n}\n"

const new_app = "pub fn name() {\n  \"new\"\n}\n"

pub fn tests() -> TestSuite {
  describe("dream_snippets", [
    check_project_tests(),
    check_project_error_tests(),
    output_tests(),
    main_tests(),
  ])
}

/// Entry point for a VM that can halt without stopping the test runner.
pub fn run_command(_input: Nil) -> Nil {
  main()
}

fn check_project_tests() -> UnitNode {
  group("validate_project", [
    it("reads a badge from a configured example folder outside test", fn() {
      // Arrange
      let example = "status = ready"
      let guide =
        "# Example\n\n### Status <a href=\"https://github.com/me/app/blob/1.1.0/examples/inputs/status.ini"
        <> snippet_badge_end
        <> "\n\n```ini\n"
        <> example
        <> "\n```\n"
      let assert Ok(directory) =
        write_project("external_example", [
          #(
            "gleam.toml",
            project_toml <> "tested_files = [\"examples/inputs\"]\n",
          ),
          #("docs/guides/status.md", guide),
          #("examples/inputs/status.ini", example <> "\n"),
        ])

      // Act
      let report = output(validate_project(directory))

      // Assert
      report
      |> should
      |> be_equal(Output(
        standard_output: [
          "0 blocks and 0 diff blocks checked in 1 file, 0 problems; 1 file block, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
        ],
        standard_error: [],
        exit_status: 0,
      ))
      |> or_fail_with("The proof should come from the configured folder")
    }),
    it("checks every kind of root, and skips what is out of scope", fn() {
      // Arrange
      let readme =
        "# App\n\n### Hello <a href=\"https://github.com/me/app/blob/1.1.0/test/snippets/hello.gleam"
        <> snippet_badge_end
        <> " <a href=\"https://github.com/me/app/blob/1.1.0/docs/guides/hello.md#hello-"
        <> guide_badge_end
        <> "\n\n```gleam\npub fn hello() {\n  \"hi\"\n}\n```\n\n#### Rename <a href=\"https://github.com/me/app/compare/1.0.0...1.1.0#diff-"
        <> get_path_digest("src/app.gleam")
        <> diff_badge_end
        <> "\n\n```diff\n--- a/src/app.gleam\n+++ b/src/app.gleam\n-  \"old\"\n+  \"new\"\n```\n"
      let untested = "```gleam\nx\n```\n"
      let guide =
        "# Hello guide\n\n### Hello <a href=\"https://github.com/me/app/blob/1.1.0/test/snippets/hello.gleam"
        <> snippet_badge_end
        <> "\n\n```gleam\npub fn hello() {\n  \"hi\"\n}\n```\n"
      let assert Ok(directory) =
        write_project("project_scope", [
          #("gleam.toml", project_toml),
          #("README.md", readme),
          #("test/snippets/hello.gleam", "pub fn hello() {\n  \"hi\"\n}\n"),
          #("docs/guide.md", "```bash illustration\ngleam run\n```\n"),
          #("docs/guides/hello.md", guide),
          #("docs/deep/more.md", "Text.\n"),
          #("docs/notes.txt", untested),
          #("docs/build/skipped.md", untested),
          #("releases/release-1.0.0.md", untested),
          #("releases/release-1.1.0.md", release_notes),
          #("CHANGELOG.md", "## [1.1.0]\n\nText.\n\n## [1.0.0]\n\n" <> untested),
          #("src/app.gleam", old_app),
        ])
      let assert Ok(Nil) = commit_and_tag(directory, "1.0.0")
      let assert Ok(Nil) =
        write(to: directory <> "/src/app.gleam", contents: new_app)

      // Act
      let result = output(validate_project(directory))

      // Assert
      result
      |> should
      |> be_equal(Output(
        standard_output: [
          "2 blocks and 1 diff block checked in 7 files, 0 problems; 0 file blocks, 0 command blocks and 0 output blocks checked; 1 illustration block",
        ],
        standard_error: [],
        exit_status: 0,
      ))
      |> or_fail_with("Only the files in scope should be checked, and pass")
    }),
    it("checks code at an older release against the real git history", fn() {
      // Arrange
      let old_code_heading =
        "### Before <a href=\"https://github.com/me/app/blob/1.0.0/src/app.gleam#L2\"><img align=\"right\" alt=\"Code at 1.0.0\" src=\"https://img.shields.io/badge/%F0%9F%93%9C_code_at-1.0.0-lightgrey.svg?style=flat-square\"></a>"
      let block = old_code_heading <> "\n\n```gleam\n  \"old\"\n```\n"
      let assert Ok(directory) =
        write_project("project_old_code", [
          #("gleam.toml", project_toml),
          #("README.md", "# App\n\n" <> block),
          #("docs/guides/upgrading.md", block),
          #("src/app.gleam", old_app),
        ])
      let assert Ok(Nil) = commit_and_tag(directory, "1.0.0")
      let assert Ok(Nil) =
        write(to: directory <> "/src/app.gleam", contents: new_app)

      // Act
      let result = output(validate_project(directory))

      // Assert
      result
      |> should
      |> be_equal(Output(
        standard_output: [
          "README.md:5: the code at an older release badge is only allowed in the guides under docs/guides and in release notes, because the README, the changelog and doc comments show only code of the current version",
          "2 blocks and 0 diff blocks checked in 3 files, 1 problem; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
        ],
        standard_error: [],
        exit_status: 1,
      ))
      |> or_fail_with("The guide block should pass, and the README block fail")
    }),
    it("reports every problem, sorted, and stops with status 1", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_problems", [
          #("gleam.toml", project_toml),
          #("docs/a.md", "```text illustration\nimport gleam/io\n```\n"),
          #("README.md", "```gleam\nx\n```\n"),
        ])

      // Act
      let result = output(validate_project(directory))

      // Assert
      result
      |> should
      |> be_equal(Output(
        standard_output: [
          "README.md:1: this gleam code block has no heading with the tested snippet badge directly above it (one blank line between is allowed)",
          "docs/a.md:2: this line looks like Gleam code in a text illustration code fence; put Gleam code in a gleam block with the tested snippet badge",
          "1 block and 0 diff blocks checked in 2 files, 2 problems; 0 file blocks, 0 command blocks and 0 output blocks checked; 1 illustration block",
        ],
        standard_error: [],
        exit_status: 1,
      ))
      |> or_fail_with("Both problems should be listed before the summary")
    }),
    it(
      "checks the release notes template of checked release notes, with the configured guide",
      fn() {
        // Arrange
        let gleam_toml =
          project_toml <> "release_notes_guide = \"docs/releasing.md\"\n"
        let notes =
          replace(release_notes, "## Testing\n\n", "") <> "\n```gleam\nx\n```\n"
        let assert Ok(directory) =
          write_project("project_release_notes", [
            #("gleam.toml", gleam_toml),
            #("releases/release-1.0.0.md", "Notes.\n"),
            #("releases/release-1.1.0.md", notes),
          ])

        // Act
        let result = output(validate_project(directory))

        // Assert
        result
        |> should
        |> be_equal(Output(
          standard_output: [
            "releases/release-1.1.0.md:1: the section \"## Testing\" is missing, but the template requires it; see \"Release notes template\" in docs/releasing.md",
            "releases/release-1.1.0.md:17: this gleam code block has no heading with the tested snippet badge directly above it (one blank line between is allowed)",
            "1 block and 0 diff blocks checked in 1 file, 2 problems; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
          ],
          standard_error: [],
          exit_status: 1,
        ))
        |> or_fail_with(
          "The template problem and the block problem should both be listed",
        )
      },
    ),
    it("checks a release notes file root at checked_from_version", fn() {
      // Arrange
      let gleam_toml =
        project_toml <> "release_notes = [\"notes/release-1.1.0.md\"]\n"
      let notes = replace(release_notes, "## Testing\n\n", "")
      let written =
        write_project("project_release_notes_file", [
          #("gleam.toml", gleam_toml),
          #("notes/release-1.1.0.md", notes),
        ])

      // Act
      let result =
        result.map(written, fn(directory) {
          output(validate_project(directory))
        })

      // Assert
      result
      |> should
      |> be_equal(
        Ok(Output(
          standard_output: [
            "notes/release-1.1.0.md:1: the section \"## Testing\" is missing, but the template requires it; see \"Release notes template\" in https://hexdocs.pm/dream_snippets/guides/release-notes-template.html",
            "0 blocks and 0 diff blocks checked in 1 file, 1 problem; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
          ],
          standard_error: [],
          exit_status: 1,
        )),
      )
      |> or_fail_with("The file root should get the template check")
    }),
    it("skips a release notes file root before checked_from_version", fn() {
      // Arrange
      let gleam_toml =
        project_toml <> "release_notes = [\"notes/release-1.0.0.md\"]\n"
      let written =
        write_project("project_old_release_notes_file", [
          #("gleam.toml", gleam_toml),
          #("notes/release-1.0.0.md", "Notes.\n"),
        ])

      // Act
      let result =
        result.map(written, fn(directory) {
          output(validate_project(directory))
        })

      // Assert
      result
      |> should
      |> be_equal(
        Ok(Output(
          standard_output: [
            "0 blocks and 0 diff blocks checked in 0 files, 0 problems; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
          ],
          standard_error: [],
          exit_status: 0,
        )),
      )
      |> or_fail_with("The file root of an older version should be skipped")
    }),
    it(
      "reports one problem for a release notes file root with no version in its name",
      fn() {
        // Arrange
        let gleam_toml =
          project_toml <> "release_notes = [\"notes/latest.md\"]\n"
        let written =
          write_project("project_misnamed_release_notes_file", [
            #("gleam.toml", gleam_toml),
            #("notes/latest.md", "Notes.\n\n```gleam\nx\n```\n"),
          ])

        // Act
        let result =
          result.map(written, fn(directory) {
            output(validate_project(directory))
          })

        // Assert
        result
        |> should
        |> be_equal(
          Ok(Output(
            standard_output: [
              "notes/latest.md:1: a release notes file must be named \"release-<version>.md\", for example \"release-1.2.0.md\"; see \"Release notes template\" in https://hexdocs.pm/dream_snippets/guides/release-notes-template.html",
              "0 blocks and 0 diff blocks checked in 1 file, 1 problem; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
            ],
            standard_error: [],
            exit_status: 1,
          )),
        )
        |> or_fail_with("The name should be the only problem")
      },
    ),
    it(
      "checks every changelog section and names HexDocs when the table is left out",
      fn() {
        // Arrange
        let gleam_toml =
          "name = \"app\"\nversion = \"1.1.0\"\nrepository = { type = \"github\", user = \"me\", repo = \"app\" }\n"
        let readme =
          "### Hello <img alt=\"Tested snippet\">\n\n```gleam\npub fn hello() {\n  \"hi\"\n}\n```\n"
        let assert Ok(directory) =
          write_project("project_defaults", [
            #("gleam.toml", gleam_toml),
            #("README.md", readme),
            #("CHANGELOG.md", "## [0.1.0]\n\n```gleam\nx\n```\n"),
          ])

        // Act
        let result = output(validate_project(directory))

        // Assert
        result
        |> should
        |> be_equal(Output(
          standard_output: [
            "CHANGELOG.md:3: this gleam code block has no heading with the tested snippet badge directly above it (one blank line between is allowed)",
            "README.md:3: the tested snippet badge is not in the exact format; copy it from https://hexdocs.pm/dream_snippets/guides/tested-code-blocks.html",
            "2 blocks and 0 diff blocks checked in 2 files, 2 problems; 0 file blocks, 0 command blocks and 0 output blocks checked; 0 illustration blocks",
          ],
          standard_error: [],
          exit_status: 1,
        ))
        |> or_fail_with(
          "The 0.1.0 section should be checked and the message should name HexDocs",
        )
      },
    ),
  ])
}

fn check_project_error_tests() -> UnitNode {
  group("check_project errors", [
    it("fails a project with no gleam.toml", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_no_toml", [#("README.md", "Text.\n")])

      // Act
      let result = validate_project(directory)

      // Assert
      result
      |> should
      |> be_equal(Error(ReadFailed("gleam.toml", Enoent)))
      |> or_fail_with("A missing gleam.toml should fail")
    }),
    it("fails a gleam.toml with no version", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_no_version", [
          #("gleam.toml", "name = \"app\"\n"),
        ])

      // Act
      let result = validate_project(directory)

      // Assert
      result
      |> should
      |> be_equal(Error(InvalidConfig(VersionNotFound)))
      |> or_fail_with("A gleam.toml with no version should fail")
    }),
    it("fails a configured root that does not exist", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_missing_root", [
          #(
            "gleam.toml",
            project_toml <> "markdown = [\"README.md\", \"GUIDE.md\"]\n",
          ),
          #("README.md", "Text.\n"),
        ])

      // Act
      let result = validate_project(directory)

      // Assert
      result
      |> should
      |> be_equal(Error(MissingRoot("GUIDE.md")))
      |> or_fail_with("A configured root must exist")
    }),
    it("fails a root that cannot be looked at", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_unlistable_root", [
          #("gleam.toml", project_toml <> "markdown = [\"README.md/inner\"]\n"),
          #("README.md", "Text.\n"),
        ])

      // Act
      let result = validate_project(directory)

      // Assert
      result
      |> should
      |> be_equal(Error(ListFailed("README.md/inner", Enotdir)))
      |> or_fail_with("A path inside a file should fail")
    }),
    it("fails a document that cannot be read", fn() {
      // Arrange
      let assert Ok(directory) =
        write_project("project_unreadable", [
          #("gleam.toml", project_toml),
          #("README.md", "Text.\n"),
        ])
      let assert Ok(Nil) =
        set_permissions_octal(directory <> "/README.md", 0o000)

      // Act
      let result = validate_project(directory)

      // Assert
      result
      |> should
      |> be_equal(Error(ReadFailed("README.md", Eacces)))
      |> or_fail_with("An unreadable document should fail")
    }),
  ])
}

fn output_tests() -> UnitNode {
  group("output and describe_error", [
    it("prints an error on standard error and stops with status 1", fn() {
      // Arrange
      let result = Error(ReadFailed("gleam.toml", Enoent))

      // Act
      let printed = output(result)

      // Assert
      printed
      |> should
      |> be_equal(Output(
        standard_output: [],
        standard_error: [
          "error: Cannot read gleam.toml: No such file or directory",
        ],
        exit_status: 1,
      ))
      |> or_fail_with("The error should go to standard error")
    }),
    it("describes every error in one line", fn() {
      // Arrange
      let errors = [
        InvalidConfig(VersionNotFound),
        ListFailed("docs", Eacces),
        ReadFailed("README.md", Eacces),
        MissingRoot("GUIDE.md"),
      ]

      // Act
      let descriptions = map(errors, format_error)

      // Assert
      descriptions
      |> should
      |> be_equal([
        "gleam.toml has no version = \"...\" line before its first [section]",
        "Cannot list docs: Permission denied",
        "Cannot read README.md: Permission denied",
        "GUIDE.md is set in [tools.dream_snippets] in gleam.toml, but it does not exist",
      ])
      |> or_fail_with("Each error should have its message")
    }),
  ])
}

fn main_tests() -> UnitNode {
  group("main", [
    it("exits with status 1 for a missing badge", fn() {
      // Arrange
      let assert Ok(folder) =
        write_project("bad_cli_badge", [
          #("gleam.toml", project_toml),
          #("README.md", "```gleam\nx\n```\n"),
        ])

      // Act
      let outcome =
        new() |> vm.directory(folder) |> run(main: run_command, input: Nil)

      // Assert
      outcome
      |> result.map(fn(ended) { #(ended.ending, ended.exit_code) })
      |> should
      |> be_equal(Ok(#(Halted, 1)))
      |> or_fail_with("A bad example should stop the command with status 1")
    }),
    it("checks this package and returns when there is no problem", fn() {
      // Act
      let result = main()

      // Assert
      result
      |> should
      |> be_equal(Nil)
      |> or_fail_with("The docs of this package should have no problem")
    }),
  ])
}
