//// Doc comment: check.heading_slug
////
//// Makes the anchor that GitHub gives a heading.

import dream_snippets/check.{heading_slug}

pub fn anchor() -> String {
  // Returns "the-requestbody-type"
  heading_slug("The `RequestBody` type")
}
