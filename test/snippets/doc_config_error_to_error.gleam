import dream_errors.{Invalid}
import dream_snippets/config.{RepeatedKey, config_error_to_error}

pub fn check_repeated_key() -> Bool {
  let cause = RepeatedKey("name")
  config_error_to_error(cause) == Invalid("Invalid project settings", cause)
}
