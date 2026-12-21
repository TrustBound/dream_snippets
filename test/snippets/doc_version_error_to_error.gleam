import dream_errors.{Invalid}
import dream_snippets/check.{InvalidVersion, version_error_to_error}

pub fn check_invalid_version() -> Bool {
  let cause = InvalidVersion("1.02.0")
  version_error_to_error(cause) == Invalid("Invalid release version", cause)
}
