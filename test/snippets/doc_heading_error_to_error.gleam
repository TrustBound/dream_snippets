import dream_errors.{Invalid}
import dream_snippets/check.{InvalidHeading, heading_error_to_error}

pub fn check_invalid_heading() -> Bool {
  let cause = InvalidHeading("## Latest")
  heading_error_to_error(cause) == Invalid("Invalid changelog heading", cause)
}
