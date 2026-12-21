//// Guide: Tested code blocks, steps 2 and 4
////
//// Finds the anchors that a guide badge can link to.

import dream_snippets/check.{get_heading_anchors}
import gleam/list.{contains}

/// The anchors of the headings of a guide, as GitHub makes them.
pub fn guide_anchors(guide: String) -> List(String) {
  get_heading_anchors(guide)
}

/// Tells whether a guide has a heading with the anchor.
pub fn has_anchor(guide: String, anchor: String) -> Bool {
  contains(get_heading_anchors(guide), anchor)
}
