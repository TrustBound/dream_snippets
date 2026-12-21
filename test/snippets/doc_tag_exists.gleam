//// Doc comment: git.tag_exists
////
//// Tells whether the tag 1.0.0 is in a repository.

import dream_snippets/git.{type GitError, Git, get_tag_status}

pub fn get_first_release_status(directory: String) -> Result(Bool, GitError) {
  // Returns Ok(True) in a repository with the tag 1.0.0
  get_tag_status(Git(program: "git", directory:), "1.0.0")
}
