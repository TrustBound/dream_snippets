//// Doc comment: check.changelog_section_name
////
//// Reads the name of a changelog section heading.

import dream_snippets/check.{type HeadingError, parse_changelog_heading}

pub fn section_name() -> Result(String, HeadingError) {
  // Returns Ok("3.0.0")
  parse_changelog_heading("## [3.0.0] - 2026-11-20")
}
