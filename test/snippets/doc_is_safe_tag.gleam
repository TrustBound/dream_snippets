//// Doc comment: check.is_safe_tag
////
//// Tells which tag names are safe to give to git.

import dream_snippets/check.{is_safe_tag}
import gleam/list.{map}

pub fn safe_tags() -> List(Bool) {
  // Returns [True, False, False]
  map(["1.2.0", "-x", "1..2"], is_safe_tag)
}
