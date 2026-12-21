//// Doc comment: check.classify_fence
////
//// Reads the kind of each fence from its info string.

import dream_snippets/check.{type BlockKind, get_fence_kind}
import gleam/list.{map}

pub fn fence_kinds() -> List(BlockKind) {
  // Returns [GleamBlock, CommandBlock("sh"), OutputBlock,
  //   IllustrationBlock("text"), FileBlock("yaml"), UnlabelledBlock]
  map(["gleam", "sh", "text", "text illustration", "yaml", ""], get_fence_kind)
}
