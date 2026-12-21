//// Guide: Getting started, step 2
////
//// The code that the guide of the example project shows.

import gleam/string.{capitalise}

pub fn greeting(name: String) -> String {
  "Hello, " <> capitalise(name) <> "!"
}
