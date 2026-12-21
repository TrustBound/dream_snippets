//// Doc comment: check.heading_slug
////
//// Makes the anchor that GitHub gives a heading.

import dream_snippets/check.{format_heading_slug}

pub fn anchor() -> String {
  // Returns "the-requestbody-type"
  format_heading_slug("The `RequestBody` type")
}
