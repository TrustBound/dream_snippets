//// Doc comment: check.repository_url
////
//// Gives the address of a GitHub repository.

import dream_snippets/check.{GitHubRepository, format_repository_url}

pub fn dream_url() -> String {
  // Returns "https://github.com/TrustBound/dream"
  format_repository_url(GitHubRepository(owner: "TrustBound", name: "dream"))
}
