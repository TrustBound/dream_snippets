import dream_errors.{Invalid}
import dream_snippets/check.{WrongTag, reason_to_error}

pub fn check_wrong_tag() -> Bool {
  let cause = WrongTag("1.0.0", "2.0.0")
  reason_to_error(cause) == Invalid("Invalid documentation", cause)
}
