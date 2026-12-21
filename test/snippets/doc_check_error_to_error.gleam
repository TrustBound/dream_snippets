import dream_errors.{NotFound}
import dream_snippets.{MissingRoot, check_error_to_error}

pub fn check_missing_root() -> Bool {
  let cause = MissingRoot("docs")
  check_error_to_error(cause) == NotFound("Missing document root", cause)
}
