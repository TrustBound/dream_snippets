//// Guide: Use it from Gleam, step 5
////
//// Builds the CheckContext of a real project, as the command does.

import dream_snippets/check.{type CheckContext, CheckContext}
import dream_snippets/config.{type Config}
import dream_snippets/git.{
  Git, get_diff_between_tags, get_diff_from_tag, get_tag_status,
  load_file_at_tag,
}
import simplifile.{read}

pub fn context_for(directory: String, configuration: Config) -> CheckContext {
  let repository = Git(program: "git", directory:)
  CheckContext(
    project: configuration.project,
    checked_from_version: configuration.checked_from_version,
    read_source: fn(path) { read(directory <> "/" <> path) },
    tag_exists: fn(tag) { get_tag_status(repository, tag) },
    diff_from_tag: fn(tag, path) { get_diff_from_tag(repository, tag, path) },
    diff_between_tags: fn(old_tag, new_tag, path) {
      get_diff_between_tags(repository, old_tag, new_tag, path)
    },
    file_at_tag: fn(tag, path) { load_file_at_tag(repository, tag, path) },
  )
}
