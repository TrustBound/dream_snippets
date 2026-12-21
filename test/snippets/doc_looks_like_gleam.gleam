//// Doc comment: check.looks_like_gleam
////
//// Tells which lines look like Gleam code.

import dream_snippets/check.{looks_like_gleam}
import gleam/list.{map}

pub fn gleam_lines() -> List(Bool) {
  // Returns [True, False, True]
  map(["import gleam/io", "npm install", "pub fn main() {"], looks_like_gleam)
}
