import dream_errors.{Failed}
import dream_snippets/git.{GitFailed, git_error_to_error}

pub fn check_git_failure() -> Bool {
  let cause = GitFailed(128, "unknown revision")
  git_error_to_error(cause) == Failed("Git command failed", cause)
}
