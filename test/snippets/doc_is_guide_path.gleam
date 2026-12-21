//// Doc comment: check.is_guide_path
////
//// Tells which paths are guides.

import dream_snippets/check.{is_guide_path}
import gleam/list.{map}

pub fn guide_paths() -> List(Bool) {
  // Returns [True, False, False]
  map(
    ["docs/guides/hello.md", "docs/hello.md", "docs/guides/hello.txt"],
    is_guide_path(_, ["docs/guides/"]),
  )
}
