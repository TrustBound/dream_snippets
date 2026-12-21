//// Check the shared error boundary with real values from each module.

import dream_errors.{Failed, Invalid, NotFound, Unavailable}
import dream_snippets.{
  InvalidConfig, ListFailed, ReadFailed, check_error_to_error,
}
import dream_snippets/check.{
  GitUnavailable, InvalidHeading, InvalidReleasePath, MissingFile,
  UnreadableFile, parse_changelog_heading, parse_release_notes_version,
  reason_to_error,
}
import dream_snippets/config.{NameNotFound}
import dream_snippets/git.{GitFailed, GitNotFound, git_error_to_error}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import simplifile.{Eacces}
import snippets/doc_check_error_to_error.{check_missing_root}
import snippets/doc_config_error_to_error.{check_repeated_key}
import snippets/doc_git_error_to_error.{check_git_failure}
import snippets/doc_heading_error_to_error.{check_invalid_heading}
import snippets/doc_reason_to_error.{check_wrong_tag}
import snippets/doc_release_path_error_to_error.{check_invalid_path}
import snippets/doc_version_error_to_error.{check_invalid_version}

pub fn tests() -> TestSuite {
  describe("Dream Errors 2", [
    it("reports invalid project configuration", fn() {
      // Arrange
      let cause = InvalidConfig(NameNotFound)

      // Act
      let actual = check_error_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Invalid("Invalid project settings", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("retains the unreadable filename and operating system reason", fn() {
      // Arrange
      let cause = ReadFailed("guide.md", Eacces)

      // Act
      let actual = check_error_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Failed("Cannot read project files", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("retains a directory listing failure", fn() {
      // Arrange
      let cause = ListFailed("docs", Eacces)

      // Act
      let actual = check_error_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Failed("Cannot read project files", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("distinguishes a missing executable from an unsuccessful command", fn() {
      // Arrange
      let cause = GitNotFound

      // Act
      let actual = git_error_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Unavailable("Git is unavailable", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("preserves the program lookup failure of a Git-backed link", fn() {
      // Arrange
      let cause = GitUnavailable(GitNotFound)

      // Act
      let actual = reason_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Unavailable("Git is unavailable", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("preserves unsuccessful Git output in a document problem", fn() {
      // Arrange
      let cause = GitUnavailable(GitFailed(128, "bad reference"))

      // Act
      let actual = reason_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Failed("Cannot read a document input", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("keeps permission errors distinct from missing files", fn() {
      // Arrange
      let cause = UnreadableFile("intro.md", Eacces)

      // Act
      let actual = reason_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(Failed("Cannot read a document input", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("identifies an absent document input", fn() {
      // Arrange
      let cause = MissingFile("intro.md")

      // Act
      let actual = reason_to_error(cause)

      // Assert
      actual
      |> should
      |> be_equal(NotFound("Missing document input", cause))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("identifies an invalid changelog line", fn() {
      // Arrange
      let cause = "## Latest"

      // Act
      let actual = parse_changelog_heading(cause)

      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidHeading(cause)))
      |> or_fail_with("Expected the original input and failure details")
    }),
    it("identifies the full path of a misnamed release", fn() {
      // Arrange
      let cause = "releases/release-1.md"

      // Act
      let actual = parse_release_notes_version(cause)

      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidReleasePath(cause)))
      |> or_fail_with("Expected the original input and failure details")
    }),

    it("keeps MissingRoot as the cause of NotFound", fn() {
      // Act
      let preserved = check_missing_root()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original CheckError and its category")
    }),
    it("keeps RepeatedKey as the cause of Invalid", fn() {
      // Act
      let preserved = check_repeated_key()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original ConfigError and its category")
    }),
    it("keeps GitFailed as the cause of Failed", fn() {
      // Act
      let preserved = check_git_failure()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original GitError and its category")
    }),
    it("keeps WrongTag as the cause of Invalid", fn() {
      // Act
      let preserved = check_wrong_tag()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original Reason and its category")
    }),
    it("keeps InvalidVersion as the cause of Invalid", fn() {
      // Act
      let preserved = check_invalid_version()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original VersionError and its category")
    }),
    it("keeps InvalidReleasePath as the cause of Invalid", fn() {
      // Act
      let preserved = check_invalid_path()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original ReleasePathError and its category")
    }),
    it("keeps InvalidHeading as the cause of Invalid", fn() {
      // Act
      let preserved = check_invalid_heading()

      // Assert
      preserved
      |> should
      |> be_equal(True)
      |> or_fail_with("Expected the original HeadingError and its category")
    }),
  ])
}
