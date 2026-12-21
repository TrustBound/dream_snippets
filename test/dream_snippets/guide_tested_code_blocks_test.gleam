//// Tests for the "Tested code blocks" guide
//// (docs/guides/tested-code-blocks.md). Each test runs a snippet of the
//// guide, or checks the example project of the guide, and asserts the
//// exact value or output that the guide shows.

import dream_snippets/check.{
  CheckContext, Report, Version, empty_report, validate_gleam_source,
}
import dream_snippets/config.{parse}
import dream_snippets/git.{GitNotFound}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import fixtures/guide_project.{
  guide_badge_end, output_file, printed, snippet_badge_end, snippet_badge_start,
}
import simplifile
import snippets/guide_tested_code_blocks_anchor.{guide_anchors, has_anchor}
import snippets/guide_tested_code_blocks_greet_lucy.{greet_lucy}
import snippets/guide_tested_code_blocks_output.{anchors_match_output_file}

/// A guide whose headings show each rule of the anchors.
const anchor_guide =
  "# Greeting users

## What's New

### The `greeting` function

### Greet a user <a href=\"x\"><img alt=\"Tested snippet\"></a>

### Greet a user <a href=\"x\"><img alt=\"Tested snippet\"></a> <a href=\"y\"><img alt=\"Guide\"></a>

## Usage

## Usage
"

pub fn tests() -> TestSuite {
  describe("tested code blocks guide", [
    it("step 2: guide_anchors gives the anchor of each heading", fn() {
      // Act
      let anchors = guide_anchors(anchor_guide)

      // Assert
      anchors
      |> should
      |> be_equal([
        "greeting-users",
        "whats-new",
        "the-greeting-function",
        "greet-a-user-",
        "greet-a-user--",
        "usage",
        "usage-1",
      ])
      |> or_fail_with("Each heading should get the GitHub anchor")
    }),
    it("step 4: has_anchor finds the anchor with the last hyphen", fn() {
      // Act
      let found = has_anchor(guide, "greet-a-user-")

      // Assert
      found
      |> should
      |> be_equal(True)
      |> or_fail_with("A heading with a badge should end with a hyphen")
    }),
    it("step 4: has_anchor does not find the anchor without it", fn() {
      // Act
      let found = has_anchor(guide, "greet-a-user")

      // Assert
      found
      |> should
      |> be_equal(False)
      |> or_fail_with("The anchor without the hyphen should not exist")
    }),
    it("step 3: the example of the doc comment returns the greeting", fn() {
      // Act
      let greeting = greet_lucy()

      // Assert
      greeting
      |> should
      |> be_equal("Hello, Lucy!")
      |> or_fail_with("The doc comment example should return the greeting")
    }),
    it("step 3: the doc comment example passes the check", fn() {
      // Arrange
      let source =
        guide_project.read(
          "test/snippets/guide_tested_code_blocks_doc_comment.gleam",
        )
      let assert Ok(configuration) = parse(guide_project.gleam_toml())
      let context =
        CheckContext(
          project: configuration.project,
          checked_from_version: Version(0, 0, 0, []),
          read_source: simplifile.read,
          tag_exists: fn(_tag) { Error(GitNotFound) },
          diff_from_tag: fn(_tag, _path) { Error(GitNotFound) },
          diff_between_tags: fn(_old_tag, _new_tag, _path) {
            Error(GitNotFound)
          },
          file_at_tag: fn(_tag, _path) { Error(GitNotFound) },
        )

      // Act
      let report = validate_gleam_source("src/my_app.gleam", source, context)

      // Assert
      report
      |> should
      |> be_equal(
        Report(
          ..empty_report(),
          blocks_checked: 1,
          diff_blocks_checked: 0,
          problems: [],
        ),
      )
      |> or_fail_with("The doc comment example should pass")
    }),
    it("step 4: a guide badge without the last hyphen fails", fn() {
      // Act
      let output =
        guide_project.check("tested_code_blocks_anchor", [
          #(snippet_path, guide_project.read(snippet_path)),
          #(guide_path, guide),
          #("README.md", readme("greet-a-user")),
        ])

      // Assert
      #(printed(output), output.exit_status)
      |> should
      |> be_equal(#(output_file("guide_tested_code_blocks_anchor_missing"), 1))
      |> or_fail_with("The anchor should be checked against the guide")
    }),
    it("step 9: Gleam code in an illustration fails", fn() {
      // Arrange
      let text_guide =
        "# Usage\n\n```text illustration\nimport my_app/greeting\n```\n\n````markdown\n### Greet a user <a href=\"x\"><img></a>\n````\n"

      // Act
      let output =
        guide_project.check("tested_code_blocks_text_fence", [
          #("docs/guides/usage.md", text_guide),
        ])

      // Assert
      #(printed(output), output.exit_status)
      |> should
      |> be_equal(#(output_file("guide_tested_code_blocks_hidden_gleam"), 1))
      |> or_fail_with("The import should be found in the illustration")
    }),
    it("step 7: the anchors match the output file", fn() {
      // Act
      let matches = anchors_match_output_file(anchor_guide)

      // Assert
      matches
      |> should
      |> be_equal(True)
      |> or_fail_with("The output file should hold the real anchors")
    }),
    it("step 7: other anchors do not match the output file", fn() {
      // Act
      let matches = anchors_match_output_file("# Other\n")

      // Assert
      matches
      |> should
      |> be_equal(False)
      |> or_fail_with("The comparison should fail for other output")
    }),
    it("step 8: package lines of the example project pass", fn() {
      // Arrange
      let guide =
        "# Install\n\n```sh\ngleam add --dev dream_snippets\n```\n\n```toml\n[dev-dependencies]\nmy_app = \">= 0.1.0 and < 1.0.0\"\n```\n"
      let gleam_toml =
        guide_project.gleam_toml()
        <> "\n[dev-dependencies]\ndream_snippets = \">= 0.1.0 and < 1.0.0\"\n"

      // Act
      let output =
        guide_project.check("tested_code_blocks_packages", [
          #("gleam.toml", gleam_toml),
          #("docs/guides/install.md", guide),
        ])

      // Assert
      #(printed(output), output.exit_status)
      |> should
      |> be_equal(#(
        "0 blocks and 0 diff blocks checked in 2 files, 0 problems; 1 file block, 1 command block and 0 output blocks checked; 0 illustration blocks\n",
        0,
      ))
      |> or_fail_with("The package lines should pass with no badge")
    }),
  ])
}

const snippet_path = "test/snippets/guide_getting_started_greeting.gleam"

const guide_path = "docs/guides/getting-started.md"

/// The guide of the example project, with one tested block.
const guide =
  "# Getting started\n\n### Greet a user <a href=\"https://github.com/me/my_app/blob/0.1.0/test/snippets/guide_getting_started_greeting.gleam\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a>\n\n```gleam\nimport gleam/string.{capitalise}\n\npub fn greeting(name: String) -> String {\n  \"Hello, \" <> capitalise(name) <> \"!\"\n}\n```\n"

/// The README of the example project, with a guide badge that links to the
/// anchor.
fn readme(anchor: String) -> String {
  "# my_app\n\n### Greet a user"
  <> snippet_badge_start
  <> "https://github.com/me/my_app/blob/0.1.0/"
  <> snippet_path
  <> snippet_badge_end
  <> " <a href=\"https://github.com/me/my_app/blob/0.1.0/"
  <> guide_path
  <> "#"
  <> anchor
  <> guide_badge_end
  <> "\n\n```gleam\nimport gleam/string.{capitalise}\n\npub fn greeting(name: String) -> String {\n  \"Hello, \" <> capitalise(name) <> \"!\"\n}\n```\n"
}
