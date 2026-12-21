import dream_errors.{Invalid}
import dream_snippets/check.{InvalidReleasePath, release_path_error_to_error}

pub fn check_invalid_path() -> Bool {
  let cause = InvalidReleasePath("release-next.md")
  release_path_error_to_error(cause) == Invalid("Invalid release path", cause)
}
