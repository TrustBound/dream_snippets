//// Guide: Release notes template, test your code
////
//// A test that fails when release notes do not follow the template.

import dream_snippets/check.{type Problem, validate_release_notes_template}
import gleam/result.{map}
import simplifile.{type FileError, read}

/// The template problems of one release notes file.
pub fn template_problems(path: String) -> Result(List(Problem), FileError) {
  use text <- map(read(path))
  validate_release_notes_template(path, text)
}

pub fn release_notes_test() {
  let assert Ok([]) = template_problems("releases/release-1.0.0.md")
}
