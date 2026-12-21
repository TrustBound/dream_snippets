//// Doc comment: check.is_tested_file
////
//// Tells which paths a file block can link to.

import dream_snippets/check.{is_tested_file}
import gleam/list.{map}

pub fn tested_paths() -> List(Bool) {
  // Returns [True, True, False]
  map(
    [".github/workflows/ci.yml", "Makefile", "docs/example.yml"],
    is_tested_file(_, ["test", ".github/", "Makefile"]),
  )
}
