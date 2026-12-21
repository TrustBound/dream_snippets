//// Doc comment: check.is_safe_path
////
//// Tells which paths are safe to give to git.

import dream_snippets/check.{is_safe_path}
import gleam/list.{map}

pub fn safe_paths() -> List(Bool) {
  // Returns [True, False, False]
  map(["src/app.gleam", "../secret.txt", "-p"], is_safe_path)
}
