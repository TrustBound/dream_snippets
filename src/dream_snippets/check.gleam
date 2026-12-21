//// The checks: each code block in a document is backed by tested code.
////
//// Every fenced code block has a kind, which `get_fence_kind` reads from
//// its info string, and each kind has its own proof (see `BlockKind`):
//// `gleam` and `diff` blocks as below; file, command and output blocks as
//// copies of files that the tests or CI use, with the same badge as a
//// Gleam snippet; `gleam add`, `gleam deps update` and `toml` dependency
//// lines with no file, from `gleam.toml` and the release of the document;
//// and illustrations, which nothing proves, but which are counted and hold
//// no Gleam code. A fence with no language is a problem. No block is
//// skipped in silence.
////
//// Each ```` ```gleam ```` block in a Markdown doc, and each one in a `///`
//// or `////` doc comment in `src/`, has a heading directly above it that
//// ends with the "tested snippet" badge. The badge links to a file in the
//// GitHub repository of the project, at the tag of the release of the
//// document (see "The release of a document" below), for example
//// `https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/name.gleam#L8-L10`.
//// The block is that whole file, or exactly that line range, byte for byte.
//// The tests of the project compile and run the file, so the code in the
//// docs is code that works.
////
//// An illustration must not hold Gleam code, because then the check would
//// not prove it. A line in an illustration is Gleam code when it is one of
//// these forms, which no other common language of the docs has (see
//// `is_likely_gleam`):
////
//// - `import a/b` (a module path with a `/`) or `import a.{...}`
//// - `fn name(` or `pub fn name(`
//// - `pub type Name`, `pub opaque type Name` or `type Name` with no `=`
//// - `use x <- ...`
//// - `let assert ...`
//// - a pipe into a module function, such as `|> list.map(`
////
//// A ```` ```markdown ```` fence holds an example document. Its fences are
//// checked like the fences of any other document, and its other lines must
//// not look like Gleam code.
////
//// A ```` ```diff ```` block shows how code changed between two releases,
//// for example in an upgrade guide. Old code does not compile on the new
//// version, so it cannot be a tested snippet. It is an excerpt of the real
//// git diff instead. Its heading ends with the "tested diff" badge, which
//// links to GitHub's compare view of one file, for example
//// `https://github.com/TrustBound/dream/compare/2.4.1...3.0.0#diff-<digest>`,
//// where `<digest>` is the SHA-256 hex digest of the file's path (GitHub's
//// own anchor for the file). The block starts with the `--- a/<path>` and
//// `+++ b/<path>` lines, then holds lines of the diff, with or without
//// `@@` hunk headers. The new tag is the tag of the release of the
//// document. For the version in `gleam.toml`, that tag does not exist
//// before the release, so the check runs `git diff <old tag> -- <path>`
//// against the working tree. For an older release, it runs
//// `git diff <old tag> <new tag> -- <path>`. Each run of lines must be in
//// that diff, in order and contiguous within one hunk.
////
//// A guide or release notes can also show code as it was at an older
//// release, next to the new code. Old code does not compile on the new
//// version, so it cannot be a tested snippet. It is proven against git
//// instead. Its heading ends with the "code at an older release" badge,
//// which links to a file at the older tag, for example
//// `https://github.com/TrustBound/dream_test/blob/2.1.3/src/dream_test/unit.gleam#L40-L52`.
//// The tag is a release before the release of the document. The check reads
//// the file with `git show <tag>:<path>`, and the block is that whole file,
//// or exactly that line range, byte for byte. The README, the changelog and
//// doc comments show only code of the current version, so this badge is a
//// problem there.
////
//// In the root README, the heading of each ```` ```gleam ```` block also
//// has the guide badge after the tested snippet badge. It links to the
//// section of a guide that shows the example (see `validate_readme`). In
//// every other document, a heading has no guide badge.
////
//// The release of a document: release notes, `release-<version>.md`, and
//// a changelog section, `## [<version>]`, belong to their own version.
//// Every other document, the `## [Unreleased]` section and the text before
//// the first changelog section belong to the version in `gleam.toml`. The
//// badge links of a document use the tag of its release. When the release
//// is the version in `gleam.toml`, its blocks are compared with the working
//// tree. When it is an older release, they are compared with the files at
//// its tag, so release notes and changelog sections stay right after a
//// version bump. Versions are ordered as semver 2.0.0 orders them (see
//// `compare_versions`).
////
//// Release notes and changelog entries are checked from the
//// `checked_from_version` of the `CheckContext` on. The ones before it are
//// skipped, for example the notes of releases from before the project
//// used tested docs.
////
//// The functions here are pure. They get files and git through a
//// `CheckContext`, so tests can give them fake files and a fake git
//// history. `dream_snippets.validate_project` lists and reads the files of a
//// real project and gives the real git to the context.

import dream_errors.{Failed, Invalid, NotFound, Unavailable}
import dream_snippets/git.{type GitError, GitFailed, GitNotFound, format_error}
import gleam/int.{max, min, parse, to_base16, to_string}
import gleam/list.{
  all, any, append, chunk, drop, drop_while, filter, filter_map, find, find_map,
  flat_map, flatten, fold, index_map, key_find, map_fold, sort, take, take_while,
  try_map,
}
import gleam/option.{
  type Option, None, Some, from_result, is_none, is_some, then, to_result,
}
import gleam/order.{type Order, Eq, Gt, Lt, break_tie, lazy_break_tie}
import gleam/result.{is_error, lazy_unwrap, map_error, replace_error, try}
import gleam/string.{
  concat, drop_end, drop_start, ends_with, from_utf_codepoints, join, lowercase,
  pop_grapheme, split, split_once, starts_with, to_graphemes, to_utf_codepoints,
  trim, trim_end, trim_start, utf_codepoint_to_int,
}
import gleam/uri.{percent_decode}
import simplifile.{type FileError, Eisdir, Enoent, Enotdir, describe_error}

// ---------------------------------------------------------------------------
// Scope
// ---------------------------------------------------------------------------

/// The kind of file that a checked root holds.
pub type DocumentKind {
  /// A Markdown document (`.md`). Each fenced code block in it is checked.
  MarkdownDocument
  /// A Gleam source file (`.gleam`). Each fenced code block in its `///`
  /// and `////` doc comments is checked.
  GleamSource
  /// A release notes file, `release-<version>.md`. It is checked like a
  /// guide of the release `<version>` when that version is
  /// `checked_from_version` or later, and skipped when it is older. A directory walk skips a file with no
  /// version in its name. A file that is itself a root and has no version
  /// in its name gets one problem, `MisnamedReleaseNotes`.
  ReleaseNotes
  /// The changelog. Its `## [<version>]` sections for `checked_from_version`
  /// and later, its `## [Unreleased]` section and the text before the first
  /// section are checked. A `## [<version>]` section belongs to the release
  /// `<version>`. The sections of versions before `checked_from_version`
  /// are skipped.
  Changelog
}

/// A release version as semver 2.0.0 writes it: `major.minor.patch`, then
/// an optional pre-release part after a `-`. `pre_release` is empty for a
/// release, and holds the identifiers of the pre-release part in order, for
/// example `[AlphanumericIdentifier("rc"), NumericIdentifier(1)]` for
/// `3.0.0-rc.1`. See `compare_versions` for the order of versions.
pub type Version {
  /// Use numeric components and an empty identifier list for a final release.
  Version(
    major: Int,
    minor: Int,
    patch: Int,
    pre_release: List(PreReleaseIdentifier),
  )
}

/// One dot-separated identifier of the pre-release part of a version.
pub type PreReleaseIdentifier {
  /// An identifier of digits only, such as `1` in `rc.1`. It has no
  /// leading zero.
  NumericIdentifier(number: Int)
  /// An identifier with a letter or a `-`, such as `rc` or `beta-2`.
  AlphanumericIdentifier(text: String)
}

/// Where the code of a release is read: the tested snippet files that its
/// docs link to, and the new side of its diff blocks.
pub type CodeSource {
  /// The working tree. The docs of the version in `gleam.toml` read it,
  /// because the tag of that version does not exist before the release.
  WorkingTree
  /// The files at the tag of an older release.
  FilesAtTag(tag: String)
}

/// The project whose docs are checked, as its `gleam.toml` describes it.
///
/// `name` is the package name, used in the message of a wrong tag. `version`
/// is the release of every document that names no release of its own: the
/// tag that its badge links must use. Release notes and changelog sections
/// of an older release use their own tag. `repository` is the
/// GitHub repository that every badge must link at. `badge_guide` is the
/// document or address that a malformed badge message tells the reader to
/// copy the badge from. `release_notes_guide` is the document or address
/// that a release notes template message tells the reader to read.
/// `guides` are the directories that hold the guides of the project, such
/// as `docs/guides`: the guide badge of a README example must link to a
/// `.md` file under one of them. `tested_files` are the files and
/// directories that the tests or CI of the project use, such as `test` and
/// `.github`: a file, command or output block must link to a file that is
/// one of them or under one of them. `dependencies` are the keys of the
/// `[dependencies]` and `[dev-dependencies]` tables of `gleam.toml`: a
/// `gleam add` or `gleam deps update` block names only them and `name`.
pub type Project {
  /// Collect the identity and validation settings of one package.
  Project(
    name: String,
    version: String,
    repository: GitHubRepository,
    badge_guide: String,
    release_notes_guide: String,
    guides: List(String),
    tested_files: List(String),
    dependencies: List(String),
  )
}

/// A GitHub repository, from the `repository` field of `gleam.toml`:
/// `owner` is its `user` and `name` its `repo`.
pub type GitHubRepository {
  /// Identify the owner and repository for matching source links.
  GitHubRepository(owner: String, name: String)
}

// ---------------------------------------------------------------------------
// The badge
// ---------------------------------------------------------------------------

/// The text between the start of a badge and its link address.
const badge_start = " <a href=\""

/// The exact text after the link address of a badge, to the end of the
/// heading.
const badge_end =
  "\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a>"

/// The exact text after the link address of a diff badge, to the end of the
/// heading.
const diff_badge_end =
  "\"><img align=\"right\" alt=\"Tested diff\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-diff-lightgreen.svg?style=flat-square\"></a>"

/// The start of the alt text and of the title of the guide badge image.
/// The title of the guide follows it: the text of its `# ` line. The guide
/// badge form is in `guide_badge_name_start`, `guide_badge_image_start`,
/// `guide_badge_title_start` and `guide_badge_image_end` only.
const guide_badge_name_start = "Guide: "

/// The exact text between the link address of a guide badge and its alt
/// text.
const guide_badge_image_start = "\"><img align=\"right\" alt=\""

/// The exact text between the alt text and the title of a guide badge.
const guide_badge_title_start = "\" title=\""

/// The exact text after the title of a guide badge, to the end of the
/// heading. The guide badge comes after the tested snippet badge.
const guide_badge_image_end =
  "\" src=\"https://img.shields.io/badge/%F0%9F%93%96_read-guide-blue.svg?style=flat-square\"></a>"

/// The text that shows that a heading has a tested snippet badge, in any
/// form.
const snippet_badge_marker = " alt=\"Tested snippet\""

/// The text that shows that a heading has a guide badge, in any form. It
/// is also in the alt text `Guide` of earlier versions.
const guide_badge_marker = " alt=\"Guide"

/// The start of a line that links to a guide from under an example, in
/// place of the guide badge. See `is_guide_text_link`.
const guide_text_link_start = "<sub>📖"

/// The start of the alt text of the "code at an older release" badge. The
/// old tag follows it. The badge form is in `old_code_badge_alt_start`,
/// `old_code_badge_image_start` and `old_code_badge_image_end` only (see
/// `old_code_badge_end`).
const old_code_badge_alt_start = "Code at "

/// The start of the image address of the "code at an older release" badge.
/// The old tag follows it, written as shields.io needs it (see
/// `shields_text`).
const old_code_badge_image_start =
  "https://img.shields.io/badge/%F0%9F%93%9C_code_at-"

/// The end of the image address of the "code at an older release" badge.
const old_code_badge_image_end = "-lightgrey.svg?style=flat-square"

/// The text that shows that a heading has a "code at an older release"
/// badge, in any form.
const old_code_badge_marker = " alt=\"" <> old_code_badge_alt_start

/// The start of the anchor that names one file in a compare view. The
/// SHA-256 hex digest of the file's path follows it.
const diff_anchor_prefix = "diff-"

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

/// One line of a document, with its 1-based line number in the file.
pub type Line {
  /// Preserve the original line number when extracting a section.
  Line(number: Int, text: String)
}

/// What the checks need from the outside.
///
/// `project` names the repository that badge links must point at and the
/// release tag that they must use. `checked_from_version` is the first
/// version whose release notes and changelog section are checked.
/// `read_source` reads a file by its path relative to the repository root.
/// `get_tag_status` tells whether a git tag is in the local clone.
/// `get_diff_from_tag` returns the text of the git diff of one path (the second
/// argument) from a tag (the first argument) to the working tree.
/// `get_diff_between_tags` returns the text of the git diff of one path (the
/// third argument) from an old tag (the first argument) to a new tag (the
/// second argument).
/// `load_file_at_tag` returns the text of one path (the second argument) as it
/// was at a tag (the first argument), or `None` when the tag has no file
/// at that path.
/// `dream_snippets.validate_project` gives them `simplifile.read`,
/// `git.get_tag_status`, `git.get_diff_from_tag`, `git.get_diff_between_tags` and
/// `git.load_file_at_tag`. Tests can give them lookups in lists, so that they do
/// not depend on real files or a real history.
pub type CheckContext {
  /// Supply project settings and the operations that read files and Git history.
  CheckContext(
    project: Project,
    checked_from_version: Version,
    read_source: fn(String) -> Result(String, FileError),
    tag_exists: fn(String) -> Result(Bool, GitError),
    diff_from_tag: fn(String, String) -> Result(String, GitError),
    diff_between_tags: fn(String, String, String) -> Result(String, GitError),
    file_at_tag: fn(String, String) -> Result(Option(String), GitError),
  )
}

/// Why a code block fails the check.
pub type Reason {
  /// A Gleam block has no heading with the badge directly above it.
  MissingBadgeHeading
  /// A Gleam block uses the old `🧪 Tested source` line next to it.
  OldTestedSourceLine
  /// The heading has a badge, but not in the exact format.
  MalformedBadge
  /// The badge links to another repository or host, or out of the
  /// repository.
  ForeignLink(url: String)
  /// The tag in the badge link is not the tag of the release of the
  /// document: the version in `gleam.toml`, or for release notes and a
  /// changelog section, their own release.
  WrongTag(found: String, expected: String)
  /// The linked file does not exist in this repository.
  MissingFile(path: String)
  /// The linked file exists but cannot be read.
  UnreadableFile(path: String, reason: FileError)
  /// The line anchor is not `#L<n>` or `#L<start>-L<end>`.
  MalformedLineRange(anchor: String)
  /// The line range starts after it ends.
  ReversedLineRange(start: Int, end: Int)
  /// The line range ends after the last line of the file.
  LineRangePastEnd(end: Int, line_count: Int)
  /// The block is not the same as the linked file or range.
  /// `first_difference_line` is the line in the document where the first
  /// difference is.
  BlockDiffers(path: String, anchor: String, first_difference_line: Int)
  /// A fence with another language holds a line that looks like Gleam.
  /// `language` is the fence language, or an empty string for none.
  HiddenGleamCode(language: String)
  /// A fence has no closing fence.
  UnclosedFence
  /// A diff block has no heading with the diff badge directly above it.
  MissingDiffBadgeHeading
  /// The heading has a diff badge, but not in the exact format.
  MalformedDiffBadge
  /// The diff badge does not link to a compare view of this repository, as
  /// `<old tag>...<new tag>#diff-<digest>`, or a tag has characters that a
  /// tag name in this repository does not have.
  NotCompareLink(url: String)
  /// The new tag in the compare link is not the tag of the release of the
  /// document (see `WrongTag`).
  WrongNewTag(found: String, expected: String)
  /// The diff block does not start with `--- a/<path>` and `+++ b/<path>`
  /// for one path, or the path has characters that are not allowed.
  MissingDiffFileHeader
  /// The diff block has no lines after its file header.
  EmptyDiffBlock
  /// The anchor in the compare link is not the digest of the path in the
  /// block. `expected` is the right anchor, with its `#`.
  WrongDiffAnchor(path: String, expected: String)
  /// The old tag in the compare link is not in the local clone.
  MissingOldTag(tag: String)
  /// git could not be run, or it failed.
  GitUnavailable(error: GitError)
  /// The file did not change between the old tag and `new_side`.
  NoDiffForPath(path: String, old_tag: String, new_side: CodeSource)
  /// A hunk header in the block is not a hunk header of the real diff, or
  /// it is out of order.
  HunkHeaderNotFound(header: String)
  /// A line of the block is not in the real diff from the old tag to
  /// `new_side` at that place.
  DiffLineNotFound(path: String, old_tag: String, new_side: CodeSource)
  /// The first line of release notes is not `# <Name> <version> Release
  /// Notes`. `found` is the first line, and `version` is the version in the
  /// file name (or `<version>` when the name has none).
  ReleaseNotesTitleMismatch(found: String, version: String)
  /// Release notes have no line that starts with `**Release Date:**`
  /// between the title and the first `##` section.
  MissingReleaseDate
  /// A `##` section of release notes is not a section of the template.
  UnknownReleaseNotesSection(section: String)
  /// A `##` section of release notes comes after `after`, but the template
  /// has it before `after`.
  ReleaseNotesSectionOutOfOrder(section: String, after: String)
  /// A `##` section of release notes is in the file again. `first_line` is
  /// the line where it is first.
  RepeatedReleaseNotesSection(section: String, first_line: Int)
  /// Release notes have two `##` sections that the template has as a
  /// choice of one, such as `Upgrading` and `Installing`. `other` is the
  /// one that comes first.
  ConflictingReleaseNotesSections(section: String, other: String)
  /// Release notes do not have a `##` section that the template requires.
  MissingReleaseNotesSection(section: String)
  /// Release notes have none of the `##` sections of a required choice,
  /// such as `Upgrading` or `Installing`.
  MissingReleaseNotesChoice(sections: List(String))
  /// A `##` section of release notes does not have a `###` heading that
  /// the template requires in it.
  MissingReleaseNotesSubsection(section: String, subsection: String)
  /// A file that a `release_notes` setting names is not named
  /// `release-<version>.md`, so the check cannot read its version.
  MisnamedReleaseNotes
  /// An example heading in the README has no guide badge after its tested
  /// snippet badge.
  MissingGuideBadge
  /// An example heading in the README has a guide badge, but not in the
  /// exact form, or not directly after the tested snippet badge.
  MalformedGuideBadge
  /// A heading outside the README has a guide badge. Only README examples
  /// have one.
  GuideBadgeNotAllowed
  /// The guide badge links to another repository or host, or out of the
  /// repository.
  ForeignGuideLink(url: String)
  /// The tag in the guide badge link is not the release tag of the
  /// document (see `CheckContext`).
  WrongGuideTag(found: String, expected: String)
  /// The guide badge links to a path that is not a `.md` file under one of
  /// the guide directories. `guides` are those directories.
  NotAGuidePath(path: String, guides: List(String))
  /// The guide badge link has no `#<anchor>` for the section of the
  /// example.
  MissingGuideAnchor(path: String)
  /// The guide file of the guide badge does not exist in this repository.
  MissingGuideFile(path: String)
  /// The guide file has no heading whose anchor is `anchor` (without its
  /// `#`). See `get_heading_anchors`.
  GuideAnchorNotFound(path: String, anchor: String)
  /// The alt text or the title of the guide badge is not `expected`:
  /// `Guide: ` and the title of the guide file at `path`.
  WrongGuideBadgeName(path: String, expected: String)
  /// The guide file at `path` has no `# ` title line outside code fences,
  /// so the guide badge cannot name it.
  UntitledGuide(path: String)
  /// A `<sub>📖 [...](...)</sub>` line links to a guide from under an
  /// example. The guide badge on the example heading is the only link from
  /// an example to its guide.
  GuideTextLink
  /// The guide file has no tested snippet badge that links to `snippet`,
  /// so it does not show the example.
  ExampleNotInGuide(path: String, snippet: String)
  /// The heading has a "code at an older release" badge, but not in the
  /// exact form, or the tag in its alt text or image is not the tag of
  /// its link.
  MalformedOldCodeBadge
  /// The heading has a "code at an older release" badge and another badge.
  OldCodeBadgeWithOtherBadge
  /// A "code at an older release" badge is in a document that is not a
  /// guide or release notes. `guides` are the guide directories.
  OldCodeNotAllowed(guides: List(String))
  /// The tag or the path of a "code at an older release" link has
  /// characters that the check does not give to git (see `is_safe_tag` and
  /// `is_safe_path`).
  UnsafeOldCodeLink(tag: String, path: String)
  /// The tag of a "code at an older release" link is not a release before
  /// `version`, the release of the document (see `WrongTag`).
  NotAnOlderRelease(tag: String, version: String)
  /// The tag of a "code at an older release" link has no file at `path`.
  MissingFileAtTag(path: String, tag: String)
  /// The block is not the same as the linked file or range at the old tag.
  /// `first_difference_line` is the line in the document where the first
  /// difference is.
  OldCodeDiffers(
    path: String,
    anchor: String,
    tag: String,
    first_difference_line: Int,
  )
  /// Release notes or a changelog section belong to the older release
  /// `tag`, so their blocks are compared with the files at that tag, but
  /// the tag is not in the local clone.
  MissingReleaseTag(tag: String)
  /// Release notes or a changelog section belong to `release`, which is not
  /// `version`, the version in `gleam.toml`, and not a release before it.
  ReleaseNotBeforeVersion(release: String, version: String)
  /// A file block (see `FileBlock`) has no heading with the tested snippet
  /// badge directly above it, and it is not a block of dependency lines.
  MissingFileBadgeHeading(language: String)
  /// A command block (see `CommandBlock`) has no heading with the tested
  /// snippet badge directly above it, and it is not a block of only
  /// `gleam add` and `gleam deps update` lines.
  MissingCommandBadgeHeading(language: String)
  /// An output block (see `OutputBlock`) has no heading with the tested
  /// snippet badge directly above it.
  MissingOutputBadgeHeading
  /// A code fence has no language, so nothing can prove its block.
  UnlabelledFence
  /// The badge of a file, command or output block links to `path`, which
  /// is not one of the `tested_files` paths of the project and not under
  /// one of them.
  UntestedFile(path: String, tested_files: List(String))
  /// A `gleam add` or `gleam deps update` line names `package`, which is
  /// not the package of the project and not a key of `[dependencies]` or
  /// `[dev-dependencies]` in `gleam.toml`.
  UnknownPackage(package: String)
  /// A `gleam add` or `gleam deps update` line has `argument`, which is
  /// not a package name, and not `--dev` on a `gleam add` line.
  UnsupportedPackageArgument(argument: String)
  /// A `gleam add` line names no package.
  GleamAddWithoutPackage
  /// A block of dependency lines names `package`, which is not the
  /// package of the project.
  ForeignDependency(package: String)
  /// The requirement of the package of the project in a block of
  /// dependency lines is `found`, but the release of the document wants
  /// `expected`.
  WrongDependencyRequirement(package: String, found: String, expected: String)
}

/// One problem: the file, the 1-based line, and why.
pub type Problem {
  /// Identify the file, line and reason for one failed check.
  Problem(file: String, line: Int, reason: Reason)
}

/// The result of checking one or more documents.
///
/// `blocks_checked` counts the Gleam code blocks that were checked, and
/// `diff_blocks_checked` the diff blocks. `file_blocks_checked`,
/// `command_blocks_checked` and `output_blocks_checked` count the blocks of
/// those kinds (see `BlockKind`), and `illustration_blocks` the blocks
/// marked as an illustration, which nothing proves.
pub type Report {
  /// Combine the checked block counts and all the problems found.
  Report(
    blocks_checked: Int,
    diff_blocks_checked: Int,
    file_blocks_checked: Int,
    command_blocks_checked: Int,
    output_blocks_checked: Int,
    illustration_blocks: Int,
    problems: List(Problem),
  )
}

/// The kind of a fenced code block, read from its info string by
/// `get_fence_kind`. Each kind has its own proof, and no kind is skipped.
pub type BlockKind {
  /// A `gleam` block: a copy of a tested snippet file, or of code at an
  /// older release.
  GleamBlock
  /// A `diff` block: a part of the real `git diff` of one file.
  DiffBlock
  /// A `markdown` or `md` block: an example document. Its fences are
  /// checked like the fences of any other document, and its other lines
  /// must not look like Gleam code.
  ExampleDocumentBlock
  /// A `bash`, `sh`, `shell` or `console` block: a copy of a script that
  /// CI or a test runs, or only `gleam add` and `gleam deps update` lines
  /// that name packages of `gleam.toml`.
  CommandBlock(language: String)
  /// A `text` block: a copy of an output file that a test compares with
  /// the real output.
  OutputBlock
  /// A block whose info string is a language and then the word
  /// `illustration`, such as `text illustration`: a diagram, a tree or a
  /// placeholder form that nothing proves. It is counted, and it must not
  /// hold Gleam code. A `gleam`, `diff`, `markdown` or `md` block is never
  /// an illustration.
  IllustrationBlock(language: String)
  /// A block with any other language, such as `yaml`, `toml` or `sql`: a
  /// copy of a file that the tests or CI use, or for `toml` only
  /// dependency lines of the package of the project.
  FileBlock(language: String)
  /// A block with no language. Nothing can prove it, so it is a problem.
  UnlabelledBlock
}

/// A link to GitHub's compare view of one file, read from a diff badge.
///
/// `anchor_digest` is the part of the anchor after `#diff-`.
pub type CompareLink {
  /// Name the two sides of a comparison in the repository.
  CompareLink(old_tag: String, new_tag: String, anchor_digest: String)
}

/// One hunk of a real git diff: its `@@` header line and the lines after
/// it, each with its `-`, `+` or space prefix.
pub type DiffHunk {
  /// Keep a hunk header with the lines belonging to it.
  DiffHunk(header: String, lines: List(String))
}

/// A run of lines in a diff block: an optional `@@` header line and the
/// lines after it, up to the next header. `first_line_number` is the line
/// number in the document of the first line after the header. The lines
/// of a block are consecutive, so the line at index `i` is at line
/// `first_line_number + i`.
type DiffSegment {
  DiffSegment(header: Option(Line), first_line_number: Int, lines: List(Line))
}

/// The kind of badge that a heading must end with.
type BadgeKind {
  SnippetBadge
  DiffBadge
}

/// A link to a tested snippet, read from a badge.
///
/// `anchor` is the line anchor with its `#`, or an empty string when the
/// link names the whole file.
pub type SnippetLink {
  /// Locate the tested file and the lines selected in that file.
  SnippetLink(tag: String, path: String, anchor: String)
}

/// The badges of an example heading, read by `parse_example_heading`.
///
/// `snippet_address` is the link address of the tested snippet badge, and
/// `guide_badge` is what the heading has of the guide badge.
pub type ExampleHeading {
  /// Keep the example title and the link that proves its code.
  ExampleHeading(snippet_address: String, guide_badge: GuideBadgeFound)
}

/// What an example heading has of the guide badge.
pub type GuideBadgeFound {
  /// The heading has no guide badge.
  NoGuideBadge
  /// The heading ends with the guide badge in the exact form, directly
  /// after the tested snippet badge. `address` is its link address, `alt`
  /// its alt text, and `title` its title, or `None` when it has none. The
  /// check compares `alt` and `title` with the title of the guide.
  GuideBadgeLink(address: String, alt: String, title: Option(String))
  /// The heading has a guide badge, but not in the exact form, or not
  /// directly after the tested snippet badge.
  BrokenGuideBadge
}

/// A link to a section of a guide, read from a guide badge.
///
/// `anchor` is the fragment after the `#`, or an empty string when the
/// link has none.
pub type GuideLink {
  /// Identify a section of a guide in the repository.
  GuideLink(tag: String, path: String, anchor: String)
}

/// The part of a file that a badge link names.
pub type LineSelection {
  /// The link has no line anchor: the block is the whole file.
  WholeFile
  /// The link ends in `#L<start>-L<end>` (or `#L<n>`, where `start` and
  /// `end` are both `n`): the block is those lines, counted from 1.
  LineRange(start: Int, end: Int)
}

/// The opening line of a fenced code block, with the kind that
/// `get_fence_kind` reads from its info string.
type FenceOpener {
  FenceOpener(indent: Int, marker: String, length: Int, kind: BlockKind)
}

/// A fenced code block. `content` has the fence indent removed.
/// `closing_line` is the line number of the closing fence, or the line
/// after the end of the document when there is none.
type FencedBlock {
  FencedBlock(
    opener: FenceOpener,
    opening_line: Int,
    content: List(Line),
    closing_line: Int,
    closed: Bool,
  )
}

/// Where the scan is: at the top level of a document, or inside an example
/// document in a `markdown` fence, where lines must not look like Gleam.
type ScanPlace {
  TopLevel
  InsideExample
}

/// The rules that depend on the kind of document, and the release that
/// the document, or the changelog section, belongs to.
type DocumentRules {
  DocumentRules(
    guide_badge: GuideBadgeRule,
    old_code: OldCodeRule,
    release: DocumentRelease,
  )
}

/// The release that the blocks of a document, or of a changelog section,
/// belong to (see `document_release`). `tag` is the tag that their badge
/// links use. `code` is where their tested snippets and the new side of
/// their diffs are read, or why they cannot be read.
type DocumentRelease {
  DocumentRelease(tag: String, code: Result(CodeSource, Reason))
}

/// A section of the changelog: its name, or `None` for the text before the
/// first section, and its lines, from its heading on.
type ChangelogSection {
  ChangelogSection(name: Option(String), lines: List(Line))
}

/// Whether a document can show code at an older release.
type OldCodeRule {
  /// A guide or release notes.
  OldCodeAllowed
  /// The README, the changelog, doc comments and other documents.
  OldCodeForbidden
}

/// Whether the example headings of a document carry the guide badge.
type GuideBadgeRule {
  /// The root README: each `gleam` block heading must end with the guide
  /// badge.
  GuideBadgeRequired
  /// Every other document: no heading may have the guide badge.
  GuideBadgeForbidden
}

/// The kind of a line in a Gleam source file.
type CommentKind {
  ItemComment
  ModuleComment
  NotDocComment
}

const identifier_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"

const digit_characters = "0123456789"

// ---------------------------------------------------------------------------
// The release notes template
// ---------------------------------------------------------------------------

/// Whether the release notes template requires a section.
pub type SectionPresence {
  /// The file must have the section. For a choice of headings, it must
  /// have one of them.
  RequiredSection
  /// The file may leave the section out.
  OptionalSection
}

/// A `##` heading that the release notes template allows.
///
/// `name` is the text of the heading after `## `. `subsections` are the
/// `###` headings that the section must have when the file has it.
pub type SectionHeading {
  /// Record where a section starts and how deeply it is nested.
  SectionHeading(name: String, subsections: List(String))
}

/// One place in the order of the release notes template. `choices` are
/// the headings that can fill the place, and a file has one of them at
/// most. With `RequiredSection`, a file has exactly one of them.
pub type TemplateSection {
  /// Specify a release section and its required subheadings.
  TemplateSection(choices: List(SectionHeading), presence: SectionPresence)
}

/// The text after the version in the title of release notes. The title is
/// `# <Name> <version> Release Notes`.
pub const release_notes_title_end = " Release Notes"

/// The start of the line that gives the release date of release notes.
pub const release_date_prefix = "**Release Date:**"

/// The `##` sections of the release notes template, in order. This is the
/// only place that holds the template. `validate_release_notes_template`
/// reads it, and the "Release notes template" guide of this package shows
/// it.
///
/// `Upgrading` is for a release that replaces an earlier one, and must
/// have a `### Migration Guide`. `Installing` is for a first release.
pub const release_notes_template = [
  TemplateSection([SectionHeading("Key Highlights", [])], RequiredSection),
  TemplateSection([SectionHeading("What's New", [])], RequiredSection),
  TemplateSection([SectionHeading("Deprecated", [])], OptionalSection),
  TemplateSection([SectionHeading("Removed", [])], OptionalSection),
  TemplateSection([SectionHeading("Bug Fixes", [])], OptionalSection),
  TemplateSection([SectionHeading("Known Limits", [])], OptionalSection),
  TemplateSection([SectionHeading("Testing", [])], RequiredSection),
  TemplateSection(
    [
      SectionHeading("Upgrading", ["Migration Guide"]),
      SectionHeading("Installing", []),
    ],
    RequiredSection,
  ),
  TemplateSection([SectionHeading("Acknowledgements", [])], OptionalSection),
  TemplateSection([SectionHeading("Documentation", [])], RequiredSection),
  TemplateSection([SectionHeading("Community", [])], RequiredSection),
]

/// A heading of release notes: its line number and its text, without the
/// `#` marks and without trailing HTML such as a badge link.
type HeadingLine {
  HeadingLine(line: Int, name: String)
}

/// A `##` section of release notes that is in the template. `place` is its
/// index in `release_notes_template`.
type FoundSection {
  FoundSection(place: Int, name: String, line: Int)
}

/// The state of the walk over the `##` headings of release notes.
/// `found` holds the first section found for each place, nearest first.
/// `latest` is the section with the highest place so far.
type TemplateScan {
  TemplateScan(
    found: List(FoundSection),
    latest: Option(FoundSection),
    problems: List(Problem),
  )
}

/// The word after the language in the info string of a fence that marks
/// its block as an illustration, as in ```` ```text illustration ````.
pub const illustration_mark = "illustration"

/// The alt text and the title of a guide badge.
type GuideBadgeName {
  GuideBadgeName(alt: String, title: Option(String))
}

// ---------------------------------------------------------------------------
// Blocks proven with no file
// ---------------------------------------------------------------------------

/// One `gleam add` or `gleam deps update` line, with the words after the
/// command.
type PackageCommand {
  GleamAdd(line: Line, arguments: List(String))
  DepsUpdate(line: Line, arguments: List(String))
}

/// One line of a block of dependency lines.
type DependencyLine {
  DependencyTable(line: Line)
  Dependency(line: Line, package: String, requirement: String)
}

const tag_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"

const path_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/"

const lowercase_letters = "abcdefghijklmnopqrstuvwxyz"

const uppercase_letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789_"

const module_path_characters = "abcdefghijklmnopqrstuvwxyz0123456789_/"

/// A release filename that does not contain a valid version.
pub type ReleasePathError {
  /// Keep the whole path so that a caller can point to the file.
  InvalidReleasePath(path: String)
}

/// A string that does not follow the release version grammar.
pub type VersionError {
  /// Preserve the exact input, including any pre-release suffix.
  InvalidVersion(text: String)
}

/// A line that is not a changelog section heading.
pub type HeadingError {
  /// Keep the rejected line so that editors can identify it.
  InvalidHeading(text: String)
}

// ---------------------------------------------------------------------------
// Release notes and the changelog
// ---------------------------------------------------------------------------

/// Tells whether a release notes file is checked: its name is
/// `release-<version>.md` and the version is `checked_from_version` or
/// later. Versions are compared as numbers, so `10.0.0` is after `3.0.0`.
///
/// ## Examples
///
/// ### Pick the release notes to check <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_checked_release_notes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{Version, is_checked_release_notes}
/// import gleam/list.{map}
///
/// pub fn checked_release_notes() -> List(Bool) {
///   let checked_from_version = Version(2, 0, 0, [])
///   // Returns [True, False, False]
///   map(
///     ["releases/release-10.0.0.md", "releases/release-1.4.0.md", "README.md"],
///     is_checked_release_notes(_, checked_from_version),
///   )
/// }
/// ```
pub fn is_checked_release_notes(
  path: String,
  checked_from_version: Version,
) -> Bool {
  case parse_release_notes_version(path) {
    Ok(version) -> is_checked_version(version, checked_from_version)
    Error(InvalidReleasePath(_)) -> False
  }
}

/// Reads the version from the name of a release notes file, for example
/// `Version(3, 0, 0, [])` from `releases/release-3.0.0.md`.
///
/// ## Examples
///
/// ### Read the version of release notes <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_release_notes_version.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type ReleasePathError, type Version, parse_release_notes_version,
/// }
///
/// pub fn version_of_release_notes() -> Result(Version, ReleasePathError) {
///   // Returns Ok(Version(major: 3, minor: 0, patch: 0, pre_release: []))
///   parse_release_notes_version("releases/release-3.0.0.md")
/// }
/// ```
pub fn parse_release_notes_version(
  path: String,
) -> Result(Version, ReleasePathError) {
  get_release_notes_name(path)
  |> try(parse_version_components)
  |> replace_error(InvalidReleasePath(path))
}

/// Reads a semver 2.0.0 version: `major.minor.patch`, then an optional
/// pre-release part after a `-`, such as `-rc.1`. The numbers have no
/// leading zero. The pre-release part is one or more identifiers separated
/// by `.`, each made of letters, digits and `-`, and an identifier of
/// digits only has no leading zero.
///
/// ## Examples
///
/// ### Read a pre-release version <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_release_version.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Version, type VersionError, parse_release_version,
/// }
///
/// pub fn release_candidate_version() -> Result(Version, VersionError) {
///   // Returns Ok(Version(major: 3, minor: 1, patch: 0, pre_release: [
///   //   AlphanumericIdentifier("rc"),
///   //   NumericIdentifier(1),
///   // ]))
///   parse_release_version("3.1.0-rc.1")
/// }
/// ```
pub fn parse_release_version(text: String) -> Result(Version, VersionError) {
  parse_version_components(text) |> replace_error(InvalidVersion(text))
}

/// Compares two versions in the order of semver 2.0.0 (section 11 of
/// semver.org): by major, then minor, then patch number. When those are
/// equal, a pre-release comes before its release. Two pre-releases compare
/// their identifiers from left to right: numeric identifiers as numbers,
/// letters in ASCII order, a numeric identifier before an alphanumeric
/// one, and a shorter list before a longer one that starts with it. This
/// is the one place where the check orders versions.
///
/// ## Examples
///
/// ### Compare two versions <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_compare_versions.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   AlphanumericIdentifier, NumericIdentifier, Version, compare_versions,
/// }
/// import gleam/order.{type Order}
///
/// pub fn compare_release_candidate() -> Order {
///   let release_candidate =
///     Version(2, 0, 0, [AlphanumericIdentifier("rc"), NumericIdentifier(1)])
///   // Returns order.Lt, because a pre-release comes before its release
///   compare_versions(release_candidate, Version(2, 0, 0, []))
/// }
/// ```
pub fn compare_versions(first: Version, second: Version) -> Order {
  int.compare(first.major, second.major)
  |> break_tie(int.compare(first.minor, second.minor))
  |> break_tie(int.compare(first.patch, second.patch))
  |> lazy_break_tie(fn() {
    compare_pre_releases(first.pre_release, second.pre_release)
  })
}

/// Checks the changelog. Its sections start at `## [<name>]` lines outside
/// code fences. The sections of versions before `checked_from_version` are
/// left out. Each other section, and the text before the first section, is
/// checked like a Markdown document, and each line keeps its line number in
/// the file.
///
/// A section whose name is a version belongs to that release: its badge
/// links use the tag of that version, and when the version is older than
/// the one in `gleam.toml`, its blocks are compared with the files at that
/// tag. So the section of an older release stays right after a version
/// bump. The `Unreleased` section, a section with another name and the
/// text before the first section belong to the version in `gleam.toml`.
///
/// ## Examples
///
/// ### Check a changelog <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_changelog.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Report, CheckContext, GitHubRepository, Project, Version,
///   validate_changelog,
/// }
/// import dream_snippets/git.{GitNotFound}
/// import simplifile.{read}
///
/// pub fn check_my_changelog() -> Report {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   let context =
///     CheckContext(
///       project:,
///       checked_from_version: Version(1, 0, 0, []),
///       read_source: read,
///       tag_exists: fn(_tag) { Error(GitNotFound) },
///       diff_from_tag: fn(_tag, _path) { Error(GitNotFound) },
///       diff_between_tags: fn(_old_tag, _new_tag, _path) { Error(GitNotFound) },
///       file_at_tag: fn(_tag, _path) { Error(GitNotFound) },
///     )
///   let changelog =
///     "# Changelog\n\n## [Unreleased]\n\n```gleam\nnew_code()\n```\n\n"
///     <> "## [0.9.0] - 2026-01-10\n\n```gleam\nold_code()\n```\n"
///   // Returns Report(..empty_report(), blocks_checked: 1, problems: [
///   //   Problem(file: "CHANGELOG.md", line: 5, reason: MissingBadgeHeading),
///   // ])
///   validate_changelog("CHANGELOG.md", changelog, context)
/// }
/// ```
pub fn validate_changelog(
  file: String,
  text: String,
  context: CheckContext,
) -> Report {
  build_numbered_lines(text, 1)
  |> split_changelog_sections
  |> filter(fn(section) {
    is_checked_section(section.name, context.checked_from_version)
  })
  |> list.map(validate_changelog_section(_, file, context))
  |> join_reports
}

/// Reads the name of a changelog section heading, for example `3.0.0` from
/// `## [3.0.0] - 2026-11-20`.
///
/// ## Examples
///
/// ### Read the name of a changelog section <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_changelog_section_name.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type HeadingError, parse_changelog_heading}
///
/// pub fn section_name() -> Result(String, HeadingError) {
///   // Returns Ok("3.0.0")
///   parse_changelog_heading("## [3.0.0] - 2026-11-20")
/// }
/// ```
pub fn parse_changelog_heading(text: String) -> Result(String, HeadingError) {
  get_section_name(text) |> replace_error(InvalidHeading(text))
}

/// Tells whether a changelog section is checked: `Unreleased`, a version
/// from `checked_from_version` on, or a name that is not a version.
///
/// ## Examples
///
/// ### Pick the changelog sections to check <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_checked_changelog_section.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{Version, is_checked_changelog_section}
/// import gleam/list.{map}
///
/// pub fn checked_sections() -> List(Bool) {
///   let checked_from_version = Version(1, 0, 0, [])
///   // Returns [True, False, True]
///   map(["Unreleased", "0.9.0", "1.2.0"], is_checked_changelog_section(
///     _,
///     checked_from_version,
///   ))
/// }
/// ```
pub fn is_checked_changelog_section(
  name: String,
  checked_from_version: Version,
) -> Bool {
  case parse_version_components(name) {
    Ok(version) -> is_checked_version(version, checked_from_version)
    Error(Nil) -> True
  }
}

/// Checks that release notes follow the release notes template.
///
/// Headings are read outside code fences only, and trailing HTML after a
/// heading, such as a badge link, is ignored. The rules are:
///
/// - The first line is `# <Name> <version> Release Notes`, where
///   `<version>` is the version in the file name and `<Name>` is any text.
/// - A line that starts with `**Release Date:**` comes after the title and
///   before the first `##` section.
/// - The `##` sections are only those of `release_notes_template`, each
///   one time at most, in its order, and each required one is there.
/// - Each section has the `###` headings that the template requires in it.
///
/// ## Parameters
///
/// - `file`: the path of the release notes, for example
///   `releases/release-3.0.0.md`. The title must use its version.
/// - `text`: the content of the release notes
///
/// ## Returns
///
/// Each problem, sorted by line, with the line where it is, or line 1 for
/// a missing title, release date or section. A missing `###` heading is at the line of its
/// `##` section. An empty list when the release notes follow the template.
///
/// ## Examples
///
/// ### Find a missing section <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_release_notes_template.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type Problem, validate_release_notes_template}
///
/// pub fn check_my_release_notes() -> List(Problem) {
///   let release_notes =
///     "# My App 1.2.0 Release Notes
///
/// **Release Date:** 2026-11-20
///
/// ## Key Highlights
///
/// ## What's New
///
/// ## Testing
///
/// ## Installing
///
/// ## Documentation
/// "
///   // Returns [
///   //   Problem(
///   //     file: "releases/release-1.2.0.md",
///   //     line: 1,
///   //     reason: MissingReleaseNotesSection("Community"),
///   //   ),
///   // ]
///   validate_release_notes_template("releases/release-1.2.0.md", release_notes)
/// }
/// ```
pub fn validate_release_notes_template(
  file: String,
  text: String,
) -> List(Problem) {
  let lines = build_numbered_lines(text, 1)
  let prose = get_prose_lines(lines, [])
  let headings = filter_map(prose, find_heading_at(_, "## "))
  let first_section_line =
    headings
    |> list.first
    |> result.map(get_heading_line)
    |> result.unwrap(list.length(lines) + 1)
  let walk =
    fold(headings, TemplateScan([], None, []), fn(walk, heading) {
      add_section_heading(file, walk, heading)
    })
  flatten([
    find_title_problems(file, lines),
    find_release_date_problems(file, prose, first_section_line),
    list.reverse(walk.problems),
    find_missing_section_problems(file, walk.found),
    flat_map(list.reverse(walk.found), fn(section) {
      find_subsection_problems(file, prose, section)
    }),
  ])
  |> sort_problems
}

// ---------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------

/// Sorts problems by file, then by line. Problems on the same line keep
/// their order.
///
/// ## Examples
///
/// ### Sort problems by file and line <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_sort_problems.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Problem, MissingBadgeHeading, MissingReleaseDate, Problem, UnclosedFence,
///   sort_problems,
/// }
///
/// pub fn sorted_problems() -> List(Problem) {
///   // Returns [
///   //   Problem("CHANGELOG.md", 4, UnclosedFence),
///   //   Problem("README.md", 2, MissingReleaseDate),
///   //   Problem("README.md", 9, MissingBadgeHeading),
///   // ]
///   sort_problems([
///     Problem("README.md", 9, MissingBadgeHeading),
///     Problem("CHANGELOG.md", 4, UnclosedFence),
///     Problem("README.md", 2, MissingReleaseDate),
///   ])
/// }
/// ```
pub fn sort_problems(problems: List(Problem)) -> List(Problem) {
  sort(problems, compare_problems)
}

/// The last line of the output, for a report of the blocks of `files`
/// files, for example
/// `412 blocks and 5 diff blocks checked in 230 files, 0 problems; 3 file blocks, 40 command blocks and 52 output blocks checked; 2 illustration blocks`.
/// The part before the `;` is the line of earlier versions. `blocks`
/// counts the `gleam` blocks. A count of 1 takes the singular, as in
/// `1 block`.
///
/// ## Examples
///
/// ### Write the summary line <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_summary.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   Problem, Report, UnlabelledFence, empty_report, summary,
/// }
///
/// pub fn summary_line() -> String {
///   let report =
///     Report(
///       ..empty_report(),
///       blocks_checked: 12,
///       diff_blocks_checked: 2,
///       command_blocks_checked: 1,
///       output_blocks_checked: 4,
///       problems: [Problem("README.md", 3, UnlabelledFence)],
///     )
///   // Returns "12 blocks and 2 diff blocks checked in 9 files, 1 problem; 0 file blocks, 1 command block and 4 output blocks checked; 0 illustration blocks"
///   summary(report, 9)
/// }
/// ```
pub fn summary(report: Report, files: Int) -> String {
  counted(report.blocks_checked, "block")
  <> " and "
  <> counted(report.diff_blocks_checked, "diff block")
  <> " checked in "
  <> counted(files, "file")
  <> ", "
  <> counted(list.length(report.problems), "problem")
  <> "; "
  <> counted(report.file_blocks_checked, "file block")
  <> ", "
  <> counted(report.command_blocks_checked, "command block")
  <> " and "
  <> counted(report.output_blocks_checked, "output block")
  <> " checked; "
  <> counted(report.illustration_blocks, "illustration block")
}

/// Describes a problem in one line, as `file:line: reason`. A control
/// character in the file name or the reason is shown in a visible form
/// (see `format_one_line`).
///
/// ## Examples
///
/// ### Describe a problem in one line <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_describe_problem.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   GitHubRepository, Problem, Project, UnclosedFence, format_problem,
/// }
///
/// pub fn problem_line() -> String {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   // Returns "README.md:14: this code fence has no closing fence"
///   format_problem(Problem("README.md", 14, UnclosedFence), project)
/// }
/// ```
pub fn format_problem(problem: Problem, project: Project) -> String {
  format_one_line(
    problem.file
    <> ":"
    <> to_string(problem.line)
    <> ": "
    <> format_reason_detail(problem.reason, project),
  )
}

/// Writes each control character of a text in a visible form, so that a
/// message is exactly one line: a line feed as `\n`, a carriage return as
/// `\r`, a tab as `\t`, and any other control character (U+0000 to
/// U+001F, U+007F to U+009F) as `\u{<hex>}`. Every message of the check
/// passes through this function: `format_problem`, `format_reason`,
/// `config.format_error` and `dream_snippets.format_error` return their
/// text through it. A text with no control character is returned as it is,
/// so a second pass changes nothing.
///
/// ## Examples
///
/// ### Keep a message on one line <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_one_line.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{format_one_line}
///
/// pub fn visible_line_break() -> String {
///   // Returns "found \\n where \" was expected", with a backslash and an n in
///   // place of the line break
///   format_one_line("found \n where \" was expected")
/// }
/// ```
pub fn format_one_line(text: String) -> String {
  text
  |> to_utf_codepoints
  |> list.map(format_visible_codepoint)
  |> concat
}

/// The address of the GitHub repository of a project, for example
/// `https://github.com/TrustBound/dream`.
///
/// ## Examples
///
/// ### Get the address of a repository <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_repository_url.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{GitHubRepository, format_repository_url}
///
/// pub fn dream_url() -> String {
///   // Returns "https://github.com/TrustBound/dream"
///   format_repository_url(GitHubRepository(owner: "TrustBound", name: "dream"))
/// }
/// ```
pub fn format_repository_url(repository: GitHubRepository) -> String {
  "https://github.com/" <> repository.owner <> "/" <> repository.name
}

/// Describes why a code block fails the check.
///
/// ## Examples
///
/// ### Describe why a block fails <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_describe_reason.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{GitHubRepository, Project, WrongTag, format_reason}
///
/// pub fn wrong_tag_reason() -> String {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   // Returns "the badge link uses the tag 1.1.0, but this file must link at the
///   // tag 1.2.0 (the docs of my_app use the version in gleam.toml)"
///   format_reason(WrongTag(found: "1.1.0", expected: "1.2.0"), project)
/// }
/// ```
pub fn format_reason(reason: Reason, project: Project) -> String {
  format_one_line(format_reason_detail(reason, project))
}

/// Adds the counts and the problems of two reports. The problems of
/// `report` come after those of `total`.
///
/// ## Examples
///
/// ### Add two reports <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_add_report.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type Report, add_report, empty_report}
///
/// pub fn two_reports() -> Report {
///   let first = check.Report(..empty_report(), blocks_checked: 2)
///   let second = check.Report(..empty_report(), output_blocks_checked: 1)
///   // Returns Report(blocks_checked: 2, diff_blocks_checked: 0,
///   //   file_blocks_checked: 0, command_blocks_checked: 0,
///   //   output_blocks_checked: 1, illustration_blocks: 0, problems: [])
///   add_report(first, second)
/// }
/// ```
pub fn add_report(total: Report, report: Report) -> Report {
  Report(
    blocks_checked: total.blocks_checked + report.blocks_checked,
    diff_blocks_checked: total.diff_blocks_checked + report.diff_blocks_checked,
    file_blocks_checked: total.file_blocks_checked + report.file_blocks_checked,
    command_blocks_checked: total.command_blocks_checked
      + report.command_blocks_checked,
    output_blocks_checked: total.output_blocks_checked
      + report.output_blocks_checked,
    illustration_blocks: total.illustration_blocks + report.illustration_blocks,
    problems: append(total.problems, report.problems),
  )
}

// ---------------------------------------------------------------------------
// Documents
// ---------------------------------------------------------------------------

/// Checks every fenced code block in a Markdown document. A document under
/// one of the `guides` directories of the project can show code at an
/// older release (see `parse_old_code_heading`). In any other document, that
/// badge is a problem.
///
/// ## Parameters
///
/// - `file`: the path of the document, used in each problem
/// - `text`: the content of the document
/// - `context`: the project, the snippet files and git (see `CheckContext`)
///
/// ## Returns
///
/// A `Report` with the number of Gleam blocks and diff blocks checked, and
/// each problem found, in the order of the document.
///
/// ## Examples
///
/// ### Check one document <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/guide_check_markdown.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Report, CheckContext, GitHubRepository, Project, Version,
///   validate_markdown,
/// }
/// import dream_snippets/git.{GitNotFound}
/// import simplifile.{read}
///
/// pub fn check_guide(guide: String) -> Report {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   let context =
///     CheckContext(
///       project:,
///       checked_from_version: Version(1, 0, 0, []),
///       read_source: read,
///       tag_exists: fn(_tag) { Error(GitNotFound) },
///       diff_from_tag: fn(_tag, _path) { Error(GitNotFound) },
///       diff_between_tags: fn(_old_tag, _new_tag, _path) { Error(GitNotFound) },
///       file_at_tag: fn(_tag, _path) { Error(GitNotFound) },
///     )
///   validate_markdown("docs/guide.md", guide, context)
/// }
/// ```
pub fn validate_markdown(
  file: String,
  text: String,
  context: CheckContext,
) -> Report {
  let old_code = case is_guide_path(file, context.project.guides) {
    True -> OldCodeAllowed
    False -> OldCodeForbidden
  }
  let rules =
    DocumentRules(
      guide_badge: GuideBadgeForbidden,
      old_code:,
      release: document_release(None, context),
    )
  scan(
    build_numbered_lines(text, 1),
    [],
    TopLevel,
    rules,
    file,
    context,
    empty_report(),
  )
}

/// Checks the root README of a project: every fenced code block, as
/// `validate_markdown` does, and the guide badge of each example.
///
/// In the README, the heading of each `gleam` block has two badges: the
/// tested snippet badge, then one space and the guide badge. Both images
/// float right, so the guide badge shows to the left of the tested snippet
/// badge:
///
/// ```markdown
/// ### Title <a href="https://github.com/<owner>/<repo>/blob/<version>/<snippet path>"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a> <a href="https://github.com/<owner>/<repo>/blob/<version>/docs/guides/<name>.md#<anchor>"><img align="right" alt="Guide" src="https://img.shields.io/badge/%F0%9F%93%96_read-guide-blue.svg?style=flat-square"></a>
/// ```
///
/// The guide badge links to a `.md` file under one of the `guides`
/// directories of the project, at the release tag, with the anchor of a
/// heading of that guide (see `get_heading_anchors`). The guide must have a
/// tested snippet badge that links to the same snippet file, so it shows
/// the example. The guide badge is checked when the tested snippet badge
/// is a link of the repository. Its problems are at the line of the
/// heading. A `diff` block heading has no guide badge.
///
/// ## Examples
///
/// ### Find a missing guide badge <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_readme.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Report, CheckContext, GitHubRepository, Project, Version, validate_readme,
/// }
/// import dream_snippets/git.{GitNotFound}
///
/// pub fn check_my_readme() -> Report {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   let context =
///     CheckContext(
///       project:,
///       checked_from_version: Version(1, 0, 0, []),
///       read_source: fn(_path) { Ok("pub const answer = 42\n") },
///       tag_exists: fn(_tag) { Error(GitNotFound) },
///       diff_from_tag: fn(_tag, _path) { Error(GitNotFound) },
///       diff_between_tags: fn(_old_tag, _new_tag, _path) { Error(GitNotFound) },
///       file_at_tag: fn(_tag, _path) { Error(GitNotFound) },
///     )
///   let heading =
///     "### The answer <a href=\"https://github.com/me/my_app/blob/1.2.0/test/snippets/answer.gleam\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a>"
///   let readme =
///     "# My app\n\n" <> heading <> "\n\n```gleam\npub const answer = 42\n```\n"
///   // Returns Report(..empty_report(), blocks_checked: 1, problems: [
///   //   Problem(file: "README.md", line: 3, reason: MissingGuideBadge),
///   // ])
///   validate_readme("README.md", readme, context)
/// }
/// ```
pub fn validate_readme(
  file: String,
  text: String,
  context: CheckContext,
) -> Report {
  let rules =
    DocumentRules(
      guide_badge: GuideBadgeRequired,
      old_code: OldCodeForbidden,
      release: document_release(None, context),
    )
  scan(
    build_numbered_lines(text, 1),
    [],
    TopLevel,
    rules,
    file,
    context,
    empty_report(),
  )
}

/// Checks release notes: every fenced code block, as `validate_markdown`
/// does for a guide, so the notes can show code at an older release (see
/// `parse_old_code_heading`), and the release notes template (see
/// `validate_release_notes_template`). The problems of the template come after
/// the problems of the code blocks.
///
/// The blocks belong to the release in the file name, for example `1.1.0`
/// for `releases/release-1.1.0.md`. Their badge links use that tag. When
/// it is the version in `gleam.toml`, the blocks are compared with the
/// working tree. When it is an older release, they are compared with the
/// files at its tag, and a diff ends at its tag. A file name with no
/// version belongs to the version in `gleam.toml`.
///
/// ## Examples
///
/// ### Check release notes <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_release_notes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Report, CheckContext, GitHubRepository, Project, Version,
///   validate_release_notes,
/// }
/// import gleam/option.{Some}
///
/// pub fn check_my_release_notes() -> Report {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   let context =
///     CheckContext(
///       project:,
///       checked_from_version: Version(1, 0, 0, []),
///       read_source: fn(_path) { Ok("") },
///       tag_exists: fn(tag) { Ok(tag == "1.1.0") },
///       diff_from_tag: fn(_tag, _path) { Ok("") },
///       diff_between_tags: fn(_old_tag, _new_tag, _path) { Ok("") },
///       file_at_tag: fn(_tag, _path) { Ok(Some("pub const answer = 41\n")) },
///     )
///   let heading =
///     "### The answer in 1.1 <a href=\"https://github.com/me/my_app/blob/1.1.0/src/app.gleam\"><img align=\"right\" alt=\"Code at 1.1.0\" src=\"https://img.shields.io/badge/%F0%9F%93%9C_code_at-1.1.0-lightgrey.svg?style=flat-square\"></a>"
///   let notes =
///     "# my_app 1.2.0 Release Notes\n\n**Release Date:** 2026-11-20\n\n"
///     <> heading
///     <> "\n\n```gleam\npub const answer = 41\n```\n"
///   // The old code block passes. The notes have no sections, so it returns
///   // Report(..empty_report(), blocks_checked: 1, problems: [
///   //   Problem(file, 1, MissingReleaseNotesSection("Key Highlights")),
///   //   Problem(file, 1, MissingReleaseNotesSection("What's New")),
///   //   Problem(file, 1, MissingReleaseNotesSection("Testing")),
///   //   Problem(file, 1, MissingReleaseNotesChoice(["Upgrading", "Installing"])),
///   //   Problem(file, 1, MissingReleaseNotesSection("Documentation")),
///   //   Problem(file, 1, MissingReleaseNotesSection("Community")),
///   // ])
///   // where file is "releases/release-1.2.0.md"
///   validate_release_notes("releases/release-1.2.0.md", notes, context)
/// }
/// ```
pub fn validate_release_notes(
  file: String,
  text: String,
  context: CheckContext,
) -> Report {
  let named_version = from_result(get_release_notes_version_text(file))
  let rules =
    DocumentRules(
      guide_badge: GuideBadgeForbidden,
      old_code: OldCodeAllowed,
      release: document_release(named_version, context),
    )
  let report =
    scan(
      build_numbered_lines(text, 1),
      [],
      TopLevel,
      rules,
      file,
      context,
      empty_report(),
    )
  Report(
    ..report,
    problems: append(
      report.problems,
      validate_release_notes_template(file, text),
    ),
  )
}

/// Checks every fenced code block in the `///` and `////` doc comments of
/// a Gleam source file.
///
/// Each run of doc comment lines of one kind is read as a Markdown
/// document: the comment prefix (`/// `, `//// `, or `///` and `////` on a
/// blank comment line) is removed, and each line keeps its line number in
/// the file. Leading spaces before the prefix are allowed, so indented doc
/// comments are checked too.
///
/// ## Examples
///
/// ### Check the doc comments of a source file <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_gleam_source.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Report, CheckContext, GitHubRepository, Project, Version,
///   validate_gleam_source,
/// }
/// import dream_snippets/git.{GitNotFound}
/// import simplifile.{read}
///
/// pub fn check_my_source() -> Report {
///   let project =
///     Project(
///       name: "my_app",
///       version: "1.2.0",
///       repository: GitHubRepository(owner: "me", name: "my_app"),
///       badge_guide: "CONTRIBUTING.md",
///       release_notes_guide: "CONTRIBUTING.md",
///       guides: ["docs/guides"],
///       tested_files: ["test", ".github"],
///       dependencies: [],
///     )
///   let context =
///     CheckContext(
///       project:,
///       checked_from_version: Version(1, 0, 0, []),
///       read_source: read,
///       tag_exists: fn(_tag) { Error(GitNotFound) },
///       diff_from_tag: fn(_tag, _path) { Error(GitNotFound) },
///       diff_between_tags: fn(_old_tag, _new_tag, _path) { Error(GitNotFound) },
///       file_at_tag: fn(_tag, _path) { Error(GitNotFound) },
///     )
///   let source =
///     "/// Says hello.
/// ///
/// /// ```gleam
/// /// hello()
/// /// ```
/// pub fn hello() -> Nil {
///   Nil
/// }
/// "
///   // Returns Report(..empty_report(), blocks_checked: 1, problems: [
///   //   Problem(file: "src/app.gleam", line: 3, reason: MissingBadgeHeading),
///   // ])
///   validate_gleam_source("src/app.gleam", source, context)
/// }
/// ```
pub fn validate_gleam_source(
  file: String,
  text: String,
  context: CheckContext,
) -> Report {
  build_numbered_lines(text, 1)
  |> list.map(parse_comment_line)
  |> chunk(by: get_comment_kind)
  |> filter_map(get_comment_run)
  |> list.map(validate_comment_run(_, file, context))
  |> join_reports
}

/// A report with no block and no problem: each count is 0.
///
/// ## Examples
///
/// ### Start with an empty report <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_empty_report.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{empty_report}
///
/// pub fn no_problems() -> Int {
///   // Returns 0
///   empty_report().blocks_checked
/// }
/// ```
pub fn empty_report() -> Report {
  Report(
    blocks_checked: 0,
    diff_blocks_checked: 0,
    file_blocks_checked: 0,
    command_blocks_checked: 0,
    output_blocks_checked: 0,
    illustration_blocks: 0,
    problems: [],
  )
}

/// Reads the kind of a fenced code block from its info string, the text
/// after the opening backticks or tildes. Every check of a block gets its
/// kind from here, so each block has exactly one kind, and a language that
/// the check does not know is a file block that needs a proof.
///
/// The language is the first word, in lowercase. `gleam`, `diff`,
/// `markdown` and `md` always give their own kind. Any other language with
/// exactly one more word, `illustration`, gives an illustration. Then
/// `bash`, `sh`, `shell` and `console` give a command block, `text` an
/// output block, and every other language a file block. An empty info
/// string gives an unlabelled block.
///
/// ## Examples
///
/// ### Read the kind of each fence <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_classify_fence.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type BlockKind, get_fence_kind}
/// import gleam/list.{map}
///
/// pub fn fence_kinds() -> List(BlockKind) {
///   // Returns [GleamBlock, CommandBlock("sh"), OutputBlock,
///   //   IllustrationBlock("text"), FileBlock("yaml"), UnlabelledBlock]
///   map(["gleam", "sh", "text", "text illustration", "yaml", ""], get_fence_kind)
/// }
/// ```
pub fn get_fence_kind(info: String) -> BlockKind {
  let words =
    info
    |> split(" ")
    |> filter(has_content)
  case words {
    [] -> UnlabelledBlock
    [language, ..rest] -> get_language_kind(lowercase(language), rest)
  }
}

/// Tells whether a path is one of the `tested_files` paths, or a file
/// under one of them. A trailing `/` of a path in the list is ignored.
///
/// ## Examples
///
/// ### Find the files that a file block can link to <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_tested_file.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{is_tested_file}
/// import gleam/list.{map}
///
/// pub fn tested_paths() -> List(Bool) {
///   // Returns [True, True, False]
///   map(
///     [".github/workflows/ci.yml", "Makefile", "docs/example.yml"],
///     is_tested_file(_, ["test", ".github/", "Makefile"]),
///   )
/// }
/// ```
pub fn is_tested_file(path: String, tested_files: List(String)) -> Bool {
  any(tested_files, is_under_tested_path(_, path))
}

/// Reads a heading line that ends with the badge, and returns the link
/// address of the badge.
///
/// The line is a Markdown heading (`#` to `######`, a space and a title),
/// then `badge_start`, the address, and exactly `badge_end`.
///
/// ## Examples
///
/// ### Read the badge of a heading <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_badge_heading.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type Reason, parse_badge_heading}
///
/// pub fn badge_address() -> Result(String, Reason) {
///   // Returns Ok("https://github.com/me/my_app/blob/1.2.0/test/snippets/hello.gleam")
///   parse_badge_heading(
///     "### Say hello <a href=\"https://github.com/me/my_app/blob/1.2.0/test/snippets/hello.gleam\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a>",
///   )
/// }
/// ```
pub fn parse_badge_heading(text: String) -> Result(String, Reason) {
  parse_heading_with_badge(text, SnippetBadge)
}

/// Reads a heading line that ends with the diff badge, and returns the link
/// address of the badge. The rules are those of `parse_badge_heading`, with
/// `diff_badge_end` in place of `badge_end`.
///
/// ## Examples
///
/// ### Read the diff badge of a heading <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_diff_badge_heading.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type Reason, parse_diff_badge_heading}
///
/// pub fn diff_badge_address() -> Result(String, Reason) {
///   // Returns Ok("https://github.com/me/my_app/compare/1.1.0...1.2.0#diff-8b96d7e46c8e7f38e04701586133706ffc625db241b80e9c73922c10b89804f8")
///   parse_diff_badge_heading(
///     "### Rename the function <a href=\"https://github.com/me/my_app/compare/1.1.0...1.2.0#diff-8b96d7e46c8e7f38e04701586133706ffc625db241b80e9c73922c10b89804f8\"><img align=\"right\" alt=\"Tested diff\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-diff-lightgreen.svg?style=flat-square\"></a>",
///   )
/// }
/// ```
pub fn parse_diff_badge_heading(text: String) -> Result(String, Reason) {
  parse_heading_with_badge(text, DiffBadge)
}

/// Reads the heading of a `gleam` block: the tested snippet badge, and the
/// guide badge after it, if any.
///
/// When the last badge of the heading is a guide badge, the text before it
/// must be a heading that ends with the tested snippet badge (see
/// `parse_badge_heading`). The guide badge is `badge_start`, the address,
/// and exactly `guide_badge_end`. When the last badge is not a guide badge,
/// the whole heading must end with the tested snippet badge, and a guide
/// badge in another place is a `BrokenGuideBadge`.
///
/// ## Examples
///
/// ### Read both badges of a README heading <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_example_heading.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type ExampleHeading, type Reason, parse_example_heading,
/// }
///
/// pub fn example_heading() -> Result(ExampleHeading, Reason) {
///   // Returns Ok(ExampleHeading(
///   //   snippet_address: "https://github.com/me/my_app/blob/1.2.0/test/snippets/hello.gleam",
///   //   guide_badge: GuideBadgeLink(
///   //     address: "https://github.com/me/my_app/blob/1.2.0/docs/guides/hello.md#say-hello",
///   //     alt: "Guide: Hello",
///   //     title: Some("Guide: Hello"),
///   //   ),
///   // ))
///   parse_example_heading(
///     "### Say hello <a href=\"https://github.com/me/my_app/blob/1.2.0/test/snippets/hello.gleam\"><img align=\"right\" alt=\"Tested snippet\" src=\"https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square\"></a> <a href=\"https://github.com/me/my_app/blob/1.2.0/docs/guides/hello.md#say-hello\"><img align=\"right\" alt=\"Guide: Hello\" title=\"Guide: Hello\" src=\"https://img.shields.io/badge/%F0%9F%93%96_read-guide-blue.svg?style=flat-square\"></a>",
///   )
/// }
/// ```
///
/// ## Errors
///
/// The `Reason` of `parse_badge_heading` when the tested snippet badge is
/// missing or not in the exact format.
pub fn parse_example_heading(text: String) -> Result(ExampleHeading, Reason) {
  let trimmed = trim(text)
  let parts = split(trimmed, badge_start)
  let last = list.last(parts) |> result.unwrap("")
  let before_last =
    parts
    |> take(list.length(parts) - 1)
    |> join(badge_start)
  case string.contains(last, guide_badge_marker) {
    True -> find_example_heading(before_last, parse_guide_badge(last))
    False -> find_example_heading(trimmed, find_other_guide_badge(trimmed))
  }
}

/// Reads a guide badge link address into a guide link. The address must be
/// a file in `repository` on GitHub, as
/// `https://github.com/<owner>/<name>/blob/<tag>/<path>#<anchor>`, with a
/// path that stays inside the repository (the rule of
/// `parse_snippet_link`).
///
/// ## Examples
///
/// ### Read a guide link <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_guide_link.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type GuideLink, type Reason, GitHubRepository, parse_guide_link,
/// }
///
/// pub fn guide_link() -> Result(GuideLink, Reason) {
///   // Returns Ok(GuideLink(
///   //   tag: "1.2.0",
///   //   path: "docs/guides/hello.md",
///   //   anchor: "say-hello",
///   // ))
///   parse_guide_link(
///     "https://github.com/me/my_app/blob/1.2.0/docs/guides/hello.md#say-hello",
///     GitHubRepository(owner: "me", name: "my_app"),
///   )
/// }
/// ```
///
/// ## Errors
///
/// `ForeignGuideLink(address)` when the address names another repository
/// or host, or a path out of the repository.
pub fn parse_guide_link(
  address: String,
  repository: GitHubRepository,
) -> Result(GuideLink, Reason) {
  parse_snippet_link(address, repository)
  |> result.map(build_guide_link)
  |> replace_error(ForeignGuideLink(address))
}

/// Reads a badge link address into a snippet link. The address must be a
/// file in `repository` on GitHub, as
/// `https://github.com/<owner>/<name>/blob/<tag>/<path>`, with a path that
/// stays inside the repository.
///
/// ## Examples
///
/// ### Read a snippet link with a line range <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_snippet_link.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Reason, type SnippetLink, GitHubRepository, parse_snippet_link,
/// }
///
/// pub fn snippet_link() -> Result(SnippetLink, Reason) {
///   // Returns Ok(SnippetLink(
///   //   tag: "1.2.0",
///   //   path: "test/snippets/hello.gleam",
///   //   anchor: "#L3-L5",
///   // ))
///   parse_snippet_link(
///     "https://github.com/me/my_app/blob/1.2.0/test/snippets/hello.gleam#L3-L5",
///     GitHubRepository(owner: "me", name: "my_app"),
///   )
/// }
/// ```
///
/// ## Errors
///
/// `ForeignLink(address)` when the address names another repository or
/// host, or a path out of the repository.
pub fn parse_snippet_link(
  address: String,
  repository: GitHubRepository,
) -> Result(SnippetLink, Reason) {
  use after_prefix <- try(
    remove_prefix(address, format_repository_url(repository) <> "/blob/")
    |> replace_error(ForeignLink(address)),
  )
  use #(tag, path_and_anchor) <- try(
    split_once(after_prefix, "/")
    |> replace_error(ForeignLink(address)),
  )
  let #(path, anchor) = split_anchor(path_and_anchor)
  case is_repository_path(path) {
    True -> Ok(SnippetLink(tag:, path:, anchor:))
    False -> Error(ForeignLink(address))
  }
}

/// Reads a line anchor: an empty string for the whole file, `#L<n>` for
/// one line, or `#L<start>-L<end>` for a range. Line numbers are positive
/// and have no leading zero.
///
/// ## Examples
///
/// ### Read a line range <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_line_selection.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type LineSelection, type Reason, parse_line_selection,
/// }
///
/// pub fn line_range() -> Result(LineSelection, Reason) {
///   // Returns Ok(LineRange(start: 3, end: 5))
///   parse_line_selection("#L3-L5")
/// }
/// ```
pub fn parse_line_selection(anchor: String) -> Result(LineSelection, Reason) {
  case anchor {
    "" -> Ok(WholeFile)
    "#L" <> lines -> parse_line_range(lines, anchor)
    _ -> Error(MalformedLineRange(anchor))
  }
}

/// Tells whether a path is a `.md` file under one of the guide
/// directories. A trailing `/` of a directory is ignored.
///
/// ## Examples
///
/// ### Find the guides <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_guide_path.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{is_guide_path}
/// import gleam/list.{map}
///
/// pub fn guide_paths() -> List(Bool) {
///   // Returns [True, False, False]
///   map(
///     ["docs/guides/hello.md", "docs/hello.md", "docs/guides/hello.txt"],
///     is_guide_path(_, ["docs/guides/"]),
///   )
/// }
/// ```
pub fn is_guide_path(path: String, guides: List(String)) -> Bool {
  ends_with(path, ".md") && any(guides, is_in_guide_directory(_, path))
}

/// The requirement that `gleam add` writes for a release:
/// `>= <release> and < <next major>.0.0`.
///
/// ## Examples
///
/// ### Write the requirement of a release <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_release_requirement.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{format_release_requirement}
///
/// pub fn requirement() -> String {
///   // Returns ">= 2.1.0-rc.1 and < 3.0.0"
///   format_release_requirement("2.1.0-rc.1")
/// }
/// ```
pub fn format_release_requirement(release: String) -> String {
  let next_major = case parse_version_components(release) {
    Ok(version) -> to_string(version.major + 1)
    Error(Nil) -> "<next major>"
  }
  ">= " <> release <> " and < " <> next_major <> ".0.0"
}

/// Reads a heading line that ends with the "code at an older release"
/// badge, and returns its link.
///
/// The line is a Markdown heading (`#` to `######`, a space and a title),
/// then one badge and nothing after it. The badge links to a file in
/// `repository` at the old tag, with an optional line range:
///
/// ```markdown
/// ### Title <a href="https://github.com/<owner>/<repo>/blob/<old tag>/<path>#L<start>-L<end>"><img align="right" alt="Code at <old tag>" src="https://img.shields.io/badge/%F0%9F%93%9C_code_at-<old tag>-lightgrey.svg?style=flat-square"></a>
/// ```
///
/// In the image address, each `-` and `_` of the tag is doubled, as
/// shields.io needs. The tag in the alt text, in the image address and in
/// the link is the same tag.
///
/// ## Examples
///
/// ### Read the badge of code at an older release <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_old_code_heading.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type Reason, type SnippetLink, GitHubRepository, parse_old_code_heading,
/// }
///
/// pub fn old_code_link() -> Result(SnippetLink, Reason) {
///   // Returns Ok(SnippetLink(
///   //   tag: "1.1.0",
///   //   path: "src/app.gleam",
///   //   anchor: "#L3-L5",
///   // ))
///   parse_old_code_heading(
///     "### Say hello in 1.1 <a href=\"https://github.com/me/my_app/blob/1.1.0/src/app.gleam#L3-L5\"><img align=\"right\" alt=\"Code at 1.1.0\" src=\"https://img.shields.io/badge/%F0%9F%93%9C_code_at-1.1.0-lightgrey.svg?style=flat-square\"></a>",
///     GitHubRepository(owner: "me", name: "my_app"),
///   )
/// }
/// ```
///
/// ## Errors
///
/// - `MalformedOldCodeBadge` when the line is not a heading, or the badge
///   is not in the exact form for the tag of its link
/// - `OldCodeBadgeWithOtherBadge` when the heading has another badge
/// - `ForeignLink(address)` when the link names another repository or
///   host, or a path out of the repository
pub fn parse_old_code_heading(
  text: String,
  repository: GitHubRepository,
) -> Result(SnippetLink, Reason) {
  let trimmed = trim(text)
  let hashes = count_leading(trimmed, "#", 0)
  parse_old_code_badge(trimmed, hashes, repository)
}

// ---------------------------------------------------------------------------
// Heading anchors
// ---------------------------------------------------------------------------

/// The anchors of the headings of a Markdown document, in order, as GitHub
/// makes them.
///
/// A heading is a line outside code fences that starts with 1 to 6 `#`
/// and a space. A closing run of `#` after a space is not part of its
/// text. Each heading gets the anchor `format_heading_slug` of its text. When an
/// anchor is already used by an earlier heading, the second heading gets
/// the anchor with `-1` after it, the third `-2`, and so on.
///
/// ## Examples
///
/// ### List the anchors of a document <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_heading_anchors.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{get_heading_anchors}
///
/// pub fn anchors() -> List(String) {
///   // Returns ["my-app", "usage", "usage-1"]
///   get_heading_anchors("# My app\n\n## Usage\n\n## Usage\n")
/// }
/// ```
pub fn get_heading_anchors(markdown: String) -> List(String) {
  let #(_seen, anchors) =
    build_numbered_lines(markdown, 1)
    |> get_prose_lines([])
    |> filter_map(fn(line) { get_heading_text(line.text) })
    |> list.map(format_heading_slug)
    |> map_fold([], add_heading_slug)
  anchors
}

/// The anchor that GitHub gives a heading with this text (one heading,
/// with no `-1` for a repeated anchor; see `get_heading_anchors`).
///
/// The rule:
///
/// 1. Remove the spaces at the start and the end of the heading text.
/// 2. Remove the Markdown and HTML marks. Inline HTML tags, such as a badge
///    link, are removed, and the text between them is kept. The spaces
///    around a tag stay. A link `[text](address)` keeps its text. Backticks
///    are removed, and the text of a code span is kept as it is. A `_` at
///    the start or end of a word outside a code span is an emphasis mark,
///    and is removed.
/// 3. Change the text to lowercase.
/// 4. Remove each character that is not a letter, a digit, a space, a
///    hyphen or an underscore. Letters and digits of every script are kept,
///    and so are combining marks.
/// 5. Change each space to a hyphen. The spaces are not trimmed after the
///    tags are removed, so each space before a badge link at the end of a
///    heading gives a hyphen at the end of the anchor.
///
/// For example, ``The `RequestBody` type`` gives `the-requestbody-type`,
/// `What's New` gives `whats-new` and `HTTP/2 over TLS` gives
/// `http2-over-tls`. `Check one document <a href="..."><img ...></a>`
/// gives `check-one-document-`, and a heading with two badge links after
/// its text, each after a space, gets two hyphens at the end.
///
/// ## Examples
///
/// ### Make the anchor of a heading <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_heading_slug.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{format_heading_slug}
///
/// pub fn anchor() -> String {
///   // Returns "the-requestbody-type"
///   format_heading_slug("The `RequestBody` type")
/// }
/// ```
pub fn format_heading_slug(heading: String) -> String {
  heading
  |> trim
  |> split("`")
  |> index_map(trim_unquoted_marks)
  |> join("")
  |> lowercase
  |> omit_non_slug_characters
  |> string.replace(" ", "-")
}

/// Reads a diff badge link address into a compare link. The address must
/// be `https://github.com/<owner>/<name>/compare/<old>...<new>#diff-<hex>`
/// for `repository`, and both tags must be safe tag names (see
/// `is_safe_tag`).
///
/// ## Examples
///
/// ### Read a compare link <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_compare_link.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{
///   type CompareLink, type Reason, GitHubRepository, parse_compare_link,
/// }
///
/// pub fn compare_link() -> Result(CompareLink, Reason) {
///   // Returns Ok(CompareLink(
///   //   old_tag: "1.1.0",
///   //   new_tag: "1.2.0",
///   //   anchor_digest: "8b96d7e46c8e7f38e04701586133706ffc625db241b80e9c73922c10b89804f8",
///   // ))
///   parse_compare_link(
///     "https://github.com/me/my_app/compare/1.1.0...1.2.0#diff-8b96d7e46c8e7f38e04701586133706ffc625db241b80e9c73922c10b89804f8",
///     GitHubRepository(owner: "me", name: "my_app"),
///   )
/// }
/// ```
///
/// ## Errors
///
/// `NotCompareLink(address)` when the address has another form.
pub fn parse_compare_link(
  address: String,
  repository: GitHubRepository,
) -> Result(CompareLink, Reason) {
  let not_compare_link = NotCompareLink(address)
  use after_prefix <- try(
    remove_prefix(address, format_repository_url(repository) <> "/compare/")
    |> replace_error(not_compare_link),
  )
  use #(range, anchor) <- try(
    split_once(after_prefix, "#")
    |> replace_error(not_compare_link),
  )
  use #(old_tag, new_tag) <- try(
    split_once(range, "...")
    |> replace_error(not_compare_link),
  )
  use anchor_digest <- try(
    remove_prefix(anchor, diff_anchor_prefix)
    |> replace_error(not_compare_link),
  )
  case is_comparison(old_tag, new_tag, anchor_digest) {
    True -> Ok(CompareLink(old_tag:, new_tag:, anchor_digest:))
    False -> Error(not_compare_link)
  }
}

/// Tells whether a text is a safe tag name to give to git: letters, digits,
/// `.`, `_` and `-`, not starting with `-` and with no `..`.
///
/// ## Examples
///
/// ### Find the safe tags <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_safe_tag.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{is_safe_tag}
/// import gleam/list.{map}
///
/// pub fn safe_tags() -> List(Bool) {
///   // Returns [True, False, False]
///   map(["1.2.0", "-x", "1..2"], is_safe_tag)
/// }
/// ```
pub fn is_safe_tag(tag: String) -> Bool {
  has_tag_characters(tag) && is_single_revision(tag)
}

/// Tells whether a text is a safe repository path to give to git: a path
/// inside the repository (see `is_repository_path`) made of letters,
/// digits, `.`, `_`, `-` and `/`, not starting with `-`.
///
/// ## Examples
///
/// ### Find the safe paths <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_is_safe_path.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{is_safe_path}
/// import gleam/list.{map}
///
/// pub fn safe_paths() -> List(Bool) {
///   // Returns [True, False, False]
///   map(["src/app.gleam", "../secret.txt", "-p"], is_safe_path)
/// }
/// ```
pub fn is_safe_path(path: String) -> Bool {
  is_repository_path(path) && has_path_characters(path)
}

/// The SHA-256 hex digest of a repository path. GitHub's compare view
/// gives each file the anchor `#diff-` followed by this digest.
///
/// ## Examples
///
/// ### Make the digest of a path <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_path_digest.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{get_path_digest}
///
/// pub fn digest() -> String {
///   // Returns "8b96d7e46c8e7f38e04701586133706ffc625db241b80e9c73922c10b89804f8"
///   get_path_digest("src/app.gleam")
/// }
/// ```
pub fn get_path_digest(path: String) -> String {
  format_sha256_hex(path)
}

/// Splits the text of a git diff into its hunks. The lines before the first
/// `@@` header (`diff --git`, `index`, `---` and `+++`) are left out.
///
/// ## Examples
///
/// ### Split a diff into hunks <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_parse_hunks.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{type DiffHunk, parse_hunks}
///
/// pub fn hunks() -> List(DiffHunk) {
///   let diff_text =
///     "diff --git a/src/app.gleam b/src/app.gleam
/// --- a/src/app.gleam
/// +++ b/src/app.gleam
/// @@ -1,3 +1,3 @@
///  pub fn name() {
/// -  \"old\"
/// +  \"new\"
///  }
/// "
///   // Returns [
///   //   DiffHunk(header: "@@ -1,3 +1,3 @@", lines: [
///   //     " pub fn name() {",
///   //     "-  \"old\"",
///   //     "+  \"new\"",
///   //     " }",
///   //   ]),
///   // ]
///   parse_hunks(diff_text)
/// }
/// ```
pub fn parse_hunks(diff_text: String) -> List(DiffHunk) {
  get_source_lines(diff_text)
  |> fold([], add_to_hunks)
  |> list.reverse
  |> list.map(restore_hunk_order)
}

// ---------------------------------------------------------------------------
// Gleam code outside gleam fences
// ---------------------------------------------------------------------------

/// Tells whether a line looks like Gleam code.
///
/// It matches only forms that the other languages in the docs (shell,
/// TOML, YAML, JavaScript, TypeScript, SQL, Elixir, Gherkin, Markdown,
/// Dockerfile, diagrams) do not have, so that their fences pass:
///
/// - `import a/b` or `import a.{...}`. JavaScript imports use quotes and
///   `from`, and Python imports have no `/` and no `.{`.
/// - `fn name(` or `pub fn name(`. Elixir writes `fn x ->` and `fn(`,
///   JavaScript writes `function`.
/// - `pub type Name`, `pub opaque type Name`, or `type Name` with no `=`.
///   TypeScript type aliases always have `=`.
/// - `use name <- ...`. Rust `use` lines have no `<-`.
/// - `let assert ...`.
/// - `|> module.function(`, a pipe into a lowercase module. Elixir and F#
///   pipes call capitalised modules (`|> Enum.map(`).
///
/// Rust also has `fn name(`; the docs have no Rust code.
///
/// ## Examples
///
/// ### Find the lines of Gleam code <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_looks_like_gleam.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets/check.{is_likely_gleam}
/// import gleam/list.{map}
///
/// pub fn gleam_lines() -> List(Bool) {
///   // Returns [True, False, True]
///   map(["import gleam/io", "npm install", "pub fn main() {"], is_likely_gleam)
/// }
/// ```
pub fn is_likely_gleam(text: String) -> Bool {
  let code = trim_start(text)
  is_gleam_definition(code) || is_gleam_expression(code)
}

/// Keep the reason for a failed document check, including file and Git failures.
///
/// ## Example
///
/// ### Keep the Reason cause <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_reason_to_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_errors.{Invalid}
/// import dream_snippets/check.{WrongTag, reason_to_error}
///
/// pub fn check_wrong_tag() -> Bool {
///   let cause = WrongTag("1.0.0", "2.0.0")
///   reason_to_error(cause) == Invalid("Invalid documentation", cause)
/// }
/// ```
pub fn reason_to_error(cause: Reason) -> dream_errors.Error(Reason) {
  case cause {
    GitUnavailable(error: GitNotFound) ->
      Unavailable("Git is unavailable", cause)
    GitUnavailable(error: GitFailed(..)) | UnreadableFile(..) ->
      Failed("Cannot read a document input", cause)
    MissingFile(..)
    | MissingGuideFile(..)
    | MissingFileAtTag(..)
    | MissingReleaseTag(..)
    | MissingOldTag(..) -> NotFound("Missing document input", cause)
    _ -> Invalid("Invalid documentation", cause)
  }
}

/// Preserve the invalid release version.
///
/// ## Example
///
/// ### Keep the VersionError cause <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_version_error_to_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_errors.{Invalid}
/// import dream_snippets/check.{InvalidVersion, version_error_to_error}
///
/// pub fn check_invalid_version() -> Bool {
///   let cause = InvalidVersion("1.02.0")
///   version_error_to_error(cause) == Invalid("Invalid release version", cause)
/// }
/// ```
pub fn version_error_to_error(
  cause: VersionError,
) -> dream_errors.Error(VersionError) {
  Invalid("Invalid release version", cause)
}

/// Keep the path that did not identify a release.
///
/// ## Example
///
/// ### Keep the ReleasePathError cause <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_release_path_error_to_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_errors.{Invalid}
/// import dream_snippets/check.{InvalidReleasePath, release_path_error_to_error}
///
/// pub fn check_invalid_path() -> Bool {
///   let cause = InvalidReleasePath("release-next.md")
///   release_path_error_to_error(cause) == Invalid("Invalid release path", cause)
/// }
/// ```
pub fn release_path_error_to_error(
  cause: ReleasePathError,
) -> dream_errors.Error(ReleasePathError) {
  Invalid("Invalid release path", cause)
}

/// Keep the text that did not identify a changelog section.
///
/// ## Example
///
/// ### Keep the HeadingError cause <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_heading_error_to_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_errors.{Invalid}
/// import dream_snippets/check.{InvalidHeading, heading_error_to_error}
///
/// pub fn check_invalid_heading() -> Bool {
///   let cause = InvalidHeading("## Latest")
///   heading_error_to_error(cause) == Invalid("Invalid changelog heading", cause)
/// }
/// ```
pub fn heading_error_to_error(
  cause: HeadingError,
) -> dream_errors.Error(HeadingError) {
  Invalid("Invalid changelog heading", cause)
}

fn parse_version_components(text: String) -> Result(Version, Nil) {
  let #(core, pre_release_text) = split_version(text)
  use pre_release <- try(parse_pre_release(pre_release_text))
  case core |> split(".") |> try_map(parse_version_number) {
    Ok([major, minor, patch]) ->
      Ok(Version(major:, minor:, patch:, pre_release:))
    Ok(_) | Error(Nil) -> Error(Nil)
  }
}

fn get_section_name(text: String) -> Result(String, Nil) {
  use rest <- try(remove_prefix(text, "## ["))
  use #(name, _after) <- result.map(split_once(rest, "]"))
  name
}

/// The version in the name of a release notes file, as it is written
/// there, for example `3.0.0-rc.1` from `releases/release-3.0.0-rc.1.md`.
fn get_release_notes_version_text(path: String) -> Result(String, Nil) {
  use version_text <- try(get_release_notes_name(path))
  use _version <- result.map(parse_version_components(version_text))
  version_text
}

fn get_release_notes_name(path: String) -> Result(String, Nil) {
  let file_name = path |> split("/") |> list.last |> result.unwrap(path)
  use rest <- try(remove_prefix(file_name, "release-"))
  remove_suffix(rest, ".md")
}

fn parse_pre_release(
  text: Option(String),
) -> Result(List(PreReleaseIdentifier), Nil) {
  case text {
    None -> Ok([])
    Some(identifiers) ->
      identifiers
      |> split(".")
      |> try_map(parse_pre_release_identifier)
  }
}

fn parse_pre_release_identifier(
  text: String,
) -> Result(PreReleaseIdentifier, Nil) {
  let is_identifier = text != "" && is_made_of(text, identifier_characters)
  parse_identifier_kind(text, is_identifier)
}

fn parse_version_number(text: String) -> Result(Int, Nil) {
  use number <- try(parse(text))
  case is_version_number(number, text) {
    True -> Ok(number)
    False -> Error(Nil)
  }
}

/// A release, with no pre-release part, comes after its pre-releases.
fn compare_pre_releases(
  first: List(PreReleaseIdentifier),
  second: List(PreReleaseIdentifier),
) -> Order {
  case first, second {
    [], [] -> Eq
    [], _ -> Gt
    _, [] -> Lt
    _, _ -> compare_identifiers(first, second)
  }
}

fn compare_identifiers(
  first: List(PreReleaseIdentifier),
  second: List(PreReleaseIdentifier),
) -> Order {
  case first, second {
    [], [] -> Eq
    [], _ -> Lt
    _, [] -> Gt
    [first_identifier, ..first_rest], [second_identifier, ..second_rest] ->
      compare_identifier(first_identifier, second_identifier)
      |> lazy_break_tie(fn() { compare_identifiers(first_rest, second_rest) })
  }
}

fn compare_identifier(
  first: PreReleaseIdentifier,
  second: PreReleaseIdentifier,
) -> Order {
  case first, second {
    NumericIdentifier(first_number), NumericIdentifier(second_number) ->
      int.compare(first_number, second_number)
    NumericIdentifier(_), AlphanumericIdentifier(_) -> Lt
    AlphanumericIdentifier(_), NumericIdentifier(_) -> Gt
    AlphanumericIdentifier(first_text), AlphanumericIdentifier(second_text) ->
      string.compare(first_text, second_text)
  }
}

/// Tells whether a version text is a release before another version text.
/// A text that is not a version is not before any version.
fn is_release_before(release: String, version: String) -> Bool {
  compare_releases(release, version) == Ok(Lt)
}

fn compare_releases(release: String, version: String) -> Result(Order, Nil) {
  use release_version <- try(parse_version_components(release))
  use project_version <- result.map(parse_version_components(version))
  compare_versions(release_version, project_version)
}

/// Decides which release the blocks of a document, or of a changelog
/// section, belong to, and where their code is read. Every check of a
/// tested snippet, a diff and a guide badge gets the tag and the code from
/// here.
///
/// `named_version` is the version that the document names for itself: the
/// version in the name of a release notes file, or in the heading of a
/// changelog section. A document that names no version (a guide, the
/// README, doc comments, the `Unreleased` section and the text before the
/// first changelog section) belongs to the version in `gleam.toml`.
///
/// The release of the version in `gleam.toml` reads the working tree. An
/// older release reads the files at its tag, so its docs stay right after
/// the next version bump. A missing tag, or a release that is neither the
/// version nor older, is the reason that the code cannot be read.
fn document_release(
  named_version: Option(String),
  context: CheckContext,
) -> DocumentRelease {
  let version = context.project.version
  case named_version {
    None -> DocumentRelease(tag: version, code: Ok(WorkingTree))
    Some(release) ->
      DocumentRelease(
        tag: release,
        code: get_release_code(release, version, context),
      )
  }
}

fn get_release_code(
  release: String,
  version: String,
  context: CheckContext,
) -> Result(CodeSource, Reason) {
  case compare_releases(release, version) {
    Ok(Eq) -> Ok(WorkingTree)
    Ok(Lt) -> require_release_tag(release, context)
    Ok(Gt) | Error(Nil) -> Error(ReleaseNotBeforeVersion(release:, version:))
  }
}

fn require_release_tag(
  tag: String,
  context: CheckContext,
) -> Result(CodeSource, Reason) {
  case context.tag_exists(tag) {
    Ok(True) -> Ok(FilesAtTag(tag))
    Ok(False) -> Error(MissingReleaseTag(tag))
    Error(error) -> Error(GitUnavailable(error))
  }
}

fn is_checked_version(version: Version, checked_from_version: Version) -> Bool {
  compare_versions(version, checked_from_version) != Lt
}

/// Splits the lines of the changelog into its sections. A section starts
/// at a `## [<name>]` heading outside code fences.
fn split_changelog_sections(lines: List(Line)) -> List(ChangelogSection) {
  let headings =
    get_prose_lines(lines, [])
    |> filter_map(find_changelog_heading)
  lines
  |> fold([], fn(sections, line) { add_section_line(sections, line, headings) })
  |> list.map(restore_section_order)
  |> list.reverse
}

/// Adds a line to the sections, which are in reverse order with their
/// lines in reverse order.
fn add_changelog_line(
  sections: List(ChangelogSection),
  line: Line,
  heading_name: Result(String, Nil),
) -> List(ChangelogSection) {
  case heading_name, sections {
    Ok(name), _ -> [
      ChangelogSection(name: Some(name), lines: [line]),
      ..sections
    ]
    Error(Nil), [] -> [ChangelogSection(name: None, lines: [line])]
    Error(Nil), [section, ..earlier] -> [
      ChangelogSection(..section, lines: [line, ..section.lines]),
      ..earlier
    ]
  }
}

fn is_checked_section(
  name: Option(String),
  checked_from_version: Version,
) -> Bool {
  case name {
    Some(name) -> is_checked_changelog_section(name, checked_from_version)
    None -> True
  }
}

/// The version that a changelog section names, or `None` when its name is
/// not a version.
fn get_section_version(name: Option(String)) -> Option(String) {
  then(name, find_version_text)
}

fn remove_prefix(text: String, prefix: String) -> Result(String, Nil) {
  case starts_with(text, prefix) {
    True -> Ok(drop_start(text, string.length(prefix)))
    False -> Error(Nil)
  }
}

fn remove_suffix(text: String, suffix: String) -> Result(String, Nil) {
  case ends_with(text, suffix) {
    True -> Ok(drop_end(text, string.length(suffix)))
    False -> Error(Nil)
  }
}

/// The lines of a document that are not in a code fence. A fence with no
/// closing fence runs to the end of the document.
fn get_prose_lines(remaining: List(Line), kept: List(Line)) -> List(Line) {
  case remaining {
    [] -> list.reverse(kept)
    [line, ..rest] -> get_prose_line(line, rest, kept)
  }
}

fn get_prose_line(
  line: Line,
  rest: List(Line),
  kept: List(Line),
) -> List(Line) {
  case parse_fence_opener(line.text) {
    None -> get_prose_lines(rest, [line, ..kept])
    Some(opener) -> {
      let #(_content, _closing, after) = split_fence(opener, rest, [])
      get_prose_lines(after, kept)
    }
  }
}

/// Reads a heading that starts with `marker`, such as `## `.
fn find_heading_at(line: Line, marker: String) -> Result(HeadingLine, Nil) {
  use rest <- result.map(remove_prefix(line.text, marker))
  let name = case split_once(rest, " <") {
    Ok(#(name, _html)) -> name
    Error(Nil) -> rest
  }
  HeadingLine(line: line.number, name: trim(name))
}

fn find_title_problems(file: String, lines: List(Line)) -> List(Problem) {
  let title =
    lines
    |> list.first
    |> result.map(get_line_text)
    |> result.unwrap("")
  let version = result.unwrap(get_release_notes_version_text(file), "<version>")
  case is_release_notes_title(title, version) {
    True -> []
    False -> [
      Problem(file:, line: 1, reason: ReleaseNotesTitleMismatch(title, version)),
    ]
  }
}

fn is_release_notes_title(title: String, version: String) -> Bool {
  title
  |> remove_prefix("# ")
  |> try(remove_suffix(_, " " <> version <> release_notes_title_end))
  |> result.map(has_visible_name)
  |> result.unwrap(False)
}

fn find_release_date_problems(
  file: String,
  prose: List(Line),
  first_section_line: Int,
) -> List(Problem) {
  let has_release_date = any(prose, is_release_date(_, first_section_line))
  case has_release_date {
    True -> []
    False -> [Problem(file:, line: 1, reason: MissingReleaseDate)]
  }
}

fn indexed_template() -> List(#(Int, TemplateSection)) {
  index_map(release_notes_template, build_template_entry)
}

fn get_template_place(name: String) -> Result(Int, Nil) {
  indexed_template()
  |> find(has_named_choice(_, name))
  |> result.map(get_template_index)
}

fn add_section_heading(
  file: String,
  walk: TemplateScan,
  heading: HeadingLine,
) -> TemplateScan {
  case get_template_place(heading.name) {
    Error(Nil) ->
      add_template_problem(
        walk,
        Problem(
          file:,
          line: heading.line,
          reason: UnknownReleaseNotesSection(heading.name),
        ),
      )
    Ok(place) ->
      add_known_section(
        file,
        walk,
        FoundSection(place:, name: heading.name, line: heading.line),
      )
  }
}

fn add_template_problem(walk: TemplateScan, problem: Problem) -> TemplateScan {
  TemplateScan(..walk, problems: [problem, ..walk.problems])
}

fn add_known_section(
  file: String,
  walk: TemplateScan,
  section: FoundSection,
) -> TemplateScan {
  case find(walk.found, is_same_section(_, section)) {
    Ok(earlier) ->
      add_template_problem(
        walk,
        Problem(
          file:,
          line: section.line,
          reason: get_second_section_reason(earlier, section),
        ),
      )
    Error(Nil) -> add_new_section(file, walk, section)
  }
}

fn get_second_section_reason(
  earlier: FoundSection,
  section: FoundSection,
) -> Reason {
  case earlier.name == section.name {
    True ->
      RepeatedReleaseNotesSection(
        section: section.name,
        first_line: earlier.line,
      )
    False ->
      ConflictingReleaseNotesSections(
        section: section.name,
        other: earlier.name,
      )
  }
}

fn add_new_section(
  file: String,
  walk: TemplateScan,
  section: FoundSection,
) -> TemplateScan {
  let found = [section, ..walk.found]
  case walk.latest {
    Some(latest) if latest.place > section.place ->
      TemplateScan(..walk, found:)
      |> add_template_problem(Problem(
        file:,
        line: section.line,
        reason: ReleaseNotesSectionOutOfOrder(
          section: section.name,
          after: latest.name,
        ),
      ))
    _ -> TemplateScan(..walk, found:, latest: Some(section))
  }
}

fn find_missing_section_problems(
  file: String,
  found: List(FoundSection),
) -> List(Problem) {
  indexed_template()
  |> filter(is_missing_section(_, found))
  |> list.map(build_missing_section_problem(_, file))
}

fn get_missing_section_reason(section: TemplateSection) -> Reason {
  case section.choices {
    [only] -> MissingReleaseNotesSection(only.name)
    choices -> MissingReleaseNotesChoice(list.map(choices, get_choice_name))
  }
}

/// The `###` headings that the template requires in a section, and that
/// the section does not have. The section runs to the next `##` heading.
fn find_subsection_problems(
  file: String,
  prose: List(Line),
  section: FoundSection,
) -> List(Problem) {
  let present =
    prose
    |> drop_while(is_before_section_body(_, section))
    |> take_while(is_section_content)
    |> filter_map(find_heading_at(_, "### "))
    |> list.map(get_heading_name)
  get_required_subsections(section.name)
  |> filter(is_missing_subsection(_, present))
  |> list.map(fn(name) {
    Problem(
      file:,
      line: section.line,
      reason: MissingReleaseNotesSubsection(
        section: section.name,
        subsection: name,
      ),
    )
  })
}

fn get_required_subsections(name: String) -> List(String) {
  release_notes_template
  |> flat_map(get_section_choices)
  |> find(is_named_choice(_, name))
  |> result.map(get_choice_subsections)
  |> result.unwrap([])
}

fn compare_problems(first: Problem, second: Problem) -> Order {
  break_tie(
    string.compare(first.file, second.file),
    int.compare(first.line, second.line),
  )
}

/// A number and a noun, in the singular for 1 and in the plural (with an
/// `s`) for every other number.
fn counted(number: Int, noun: String) -> String {
  let plural_end = case number {
    1 -> ""
    _ -> "s"
  }
  to_string(number) <> " " <> noun <> plural_end
}

fn format_visible_codepoint(codepoint: UtfCodepoint) -> String {
  case utf_codepoint_to_int(codepoint) {
    0x0A -> "\\n"
    0x0D -> "\\r"
    0x09 -> "\\t"
    number if number < 0x20 || number >= 0x7F && number < 0xA0 ->
      "\\u{" <> to_base16(number) <> "}"
    _ -> from_utf_codepoints([codepoint])
  }
}

/// The end of the message of a wrong tag: where the expected tag comes
/// from. The docs of the version in `gleam.toml` link at that version.
/// Release notes and changelog sections of an older release link at their
/// own release, which is never the version in `gleam.toml`.
fn get_tag_rule(expected: String, project: Project) -> String {
  case expected == project.version {
    True ->
      " (the docs of " <> project.name <> " use the version in gleam.toml)"
    False ->
      " (release notes and changelog sections link at the tag of their own release)"
  }
}

/// Names the release that code at an older release must come before.
fn get_release_name(release: String, project: Project) -> String {
  case release == project.version {
    True -> ", the version in gleam.toml"
    False -> ", the release of these release notes"
  }
}

/// The text of the `git diff` command of a diff block: from the old tag to
/// the working tree, or to the tag of an older release.
fn get_diff_command(
  path: String,
  old_tag: String,
  new_side: CodeSource,
) -> String {
  let new_tag = case new_side {
    WorkingTree -> ""
    FilesAtTag(tag:) -> " " <> tag
  }
  "git diff " <> old_tag <> new_tag <> " -- " <> path
}

fn format_missing_diff(
  path: String,
  old_tag: String,
  new_side: CodeSource,
) -> String {
  case new_side {
    WorkingTree -> path <> " has no changes since the tag " <> old_tag
    FilesAtTag(tag:) ->
      path <> " has no changes between the tags " <> old_tag <> " and " <> tag
  }
}

fn format_reason_detail(reason: Reason, project: Project) -> String {
  case reason {
    MissingBadgeHeading ->
      "this gleam code block has no heading with the tested snippet badge directly above it (one blank line between is allowed)"
    OldTestedSourceLine ->
      "the old \"🧪 Tested source\" line is not used now; put the tested snippet badge at the end of the heading above the code block"
    MalformedBadge ->
      "the tested snippet badge is not in the exact format; copy it from "
      <> project.badge_guide
    ForeignLink(url:) ->
      "the badge link "
      <> url
      <> " does not point at a file in "
      <> format_repository_url(project.repository)
    WrongTag(found:, expected:) ->
      "the badge link uses the tag "
      <> found
      <> ", but this file must link at the tag "
      <> expected
      <> get_tag_rule(expected, project)
    MissingFile(path:) ->
      "the badge links to "
      <> path
      <> ", which is not a file in this repository"
    UnreadableFile(path:, reason:) ->
      "cannot read " <> path <> ": " <> describe_error(reason)
    MalformedLineRange(anchor:) ->
      "the line anchor " <> anchor <> " is not #L<n> or #L<start>-L<end>"
    ReversedLineRange(start:, end:) ->
      "the line range starts at line "
      <> to_string(start)
      <> ", after its end at line "
      <> to_string(end)
    LineRangePastEnd(end:, line_count:) ->
      "the line range ends at line "
      <> to_string(end)
      <> ", but the file has "
      <> to_string(line_count)
      <> " lines"
    BlockDiffers(path:, anchor:, first_difference_line:) ->
      "the code block is not the same as "
      <> path
      <> anchor
      <> "; the first difference is at line "
      <> to_string(first_difference_line)
    HiddenGleamCode(language:) ->
      "this line looks like Gleam code in "
      <> format_fence_language(language)
      <> "; put Gleam code in a gleam block with the tested snippet badge"
    UnclosedFence -> "this code fence has no closing fence"
    MissingDiffBadgeHeading ->
      "this diff block has no heading with the tested diff badge directly above it (one blank line between is allowed)"
    MalformedDiffBadge ->
      "the tested diff badge is not in the exact format; copy it from "
      <> project.badge_guide
    NotCompareLink(url:) ->
      "the diff badge link "
      <> url
      <> " is not "
      <> format_repository_url(project.repository)
      <> "/compare/<old tag>...<new tag>#diff-<digest>"
    WrongNewTag(found:, expected:) ->
      "the compare link ends at the tag "
      <> found
      <> ", but this file must use the new tag "
      <> expected
      <> get_tag_rule(expected, project)
    MissingDiffFileHeader ->
      "the diff block does not start with \"--- a/<path>\" and \"+++ b/<path>\" for one path of letters, digits and . _ - /"
    EmptyDiffBlock -> "the diff block has no diff lines after its file header"
    WrongDiffAnchor(path:, expected:) ->
      "the compare link anchor is not the one for "
      <> path
      <> "; use "
      <> expected
    MissingOldTag(tag:) ->
      "the tag "
      <> tag
      <> " is not in this clone; fetch the tags with \"git fetch --tags\" (a shallow clone has none)"
    GitUnavailable(error:) -> "cannot run git: " <> format_error(error)
    NoDiffForPath(path:, old_tag:, new_side:) ->
      format_missing_diff(path, old_tag, new_side)
    HunkHeaderNotFound(header:) ->
      "the hunk header "
      <> header
      <> " is not a hunk header of the real diff, or it is out of order"
    DiffLineNotFound(path:, old_tag:, new_side:) ->
      "this line is not in \""
      <> get_diff_command(path, old_tag, new_side)
      <> "\" at this place; a diff block shows lines of the real diff, in order and contiguous within a hunk"
    ReleaseNotesTitleMismatch(found:, version:) ->
      "the first line is \""
      <> found
      <> "\", but the template wants the title \"# <Name> "
      <> version
      <> release_notes_title_end
      <> "\""
      <> get_template_pointer(project)
    MissingReleaseDate ->
      "there is no line that starts with \""
      <> release_date_prefix
      <> "\" between the title and the first section, but the template wants one there"
      <> get_template_pointer(project)
    UnknownReleaseNotesSection(section:) ->
      parse_quoted_section(section)
      <> " is not a section of the release notes template"
      <> get_template_pointer(project)
    ReleaseNotesSectionOutOfOrder(section:, after:) ->
      parse_quoted_section(section)
      <> " comes after "
      <> parse_quoted_section(after)
      <> ", but the template has it before "
      <> parse_quoted_section(after)
      <> get_template_pointer(project)
    RepeatedReleaseNotesSection(section:, first_line:) ->
      parse_quoted_section(section)
      <> " is in the file again (first at line "
      <> to_string(first_line)
      <> "), but the template has each section one time at most"
      <> get_template_pointer(project)
    ConflictingReleaseNotesSections(section:, other:) ->
      parse_quoted_section(other)
      <> " and "
      <> parse_quoted_section(section)
      <> " are both in the file, but the template allows only one of them"
      <> get_template_pointer(project)
    MissingReleaseNotesSection(section:) ->
      "the section "
      <> parse_quoted_section(section)
      <> " is missing, but the template requires it"
      <> get_template_pointer(project)
    MissingReleaseNotesChoice(sections:) ->
      "neither "
      <> sections |> list.map(parse_quoted_section) |> join(" nor ")
      <> " is in the file, but the template requires one of them"
      <> get_template_pointer(project)
    MisnamedReleaseNotes ->
      "a release notes file must be named \"release-<version>.md\", for example \"release-1.2.0.md\""
      <> get_template_pointer(project)
    MissingReleaseNotesSubsection(section:, subsection:) ->
      parse_quoted_section(section)
      <> " has no \"### "
      <> subsection
      <> "\", but the template requires it in that section"
      <> get_template_pointer(project)
    MissingGuideBadge ->
      "this README example heading has no guide badge after its tested snippet badge; copy the heading from "
      <> project.badge_guide
    MalformedGuideBadge ->
      "the guide badge is not in the exact format, or it is not directly after the tested snippet badge; copy the heading from "
      <> project.badge_guide
    GuideBadgeNotAllowed ->
      "this heading has a guide badge, but only README example headings have one; here the heading has only the tested snippet badge"
    ForeignGuideLink(url:) ->
      "the guide badge link "
      <> url
      <> " does not point at a file in "
      <> format_repository_url(project.repository)
    WrongGuideTag(found:, expected:) ->
      "the guide badge link uses the tag "
      <> found
      <> ", but this file must link at the tag "
      <> expected
      <> get_tag_rule(expected, project)
    NotAGuidePath(path:, guides:) ->
      "the guide badge links to "
      <> path
      <> ", but it must link to a .md file under "
      <> join(guides, " or ")
    MissingGuideAnchor(path:) ->
      "the guide badge link to "
      <> path
      <> " has no #<anchor>, but it must name the guide section of this example"
    MissingGuideFile(path:) ->
      "the guide badge links to "
      <> path
      <> ", which is not a file in this repository"
    GuideAnchorNotFound(path:, anchor:) ->
      "the guide badge links to the anchor #"
      <> anchor
      <> ", but "
      <> path
      <> " has no heading with that anchor"
    ExampleNotInGuide(path:, snippet:) ->
      path
      <> " has no tested snippet badge that links to "
      <> snippet
      <> ", but the guide of a README example must show that example"
    WrongGuideBadgeName(path:, expected:) ->
      "the guide badge must name its guide: alt=\""
      <> expected
      <> "\" and title=\""
      <> expected
      <> "\", from the \"# \" title line of "
      <> path
    UntitledGuide(path:) ->
      path
      <> " has no \"# \" title line outside code blocks, but the guide badge names its guide by that title"
    GuideTextLink ->
      "this line links to a guide from an example; remove it, because the guide badge on the example heading is the link to the guide"
    MalformedOldCodeBadge ->
      "the code at an older release badge is not in the exact format, or the tag in its alt text or image is not the tag of its link; copy it from "
      <> project.badge_guide
    OldCodeBadgeWithOtherBadge ->
      "this heading has the code at an older release badge and another badge, but a heading with that badge has no other badge"
    OldCodeNotAllowed(guides:) ->
      "the code at an older release badge is only allowed in the guides under "
      <> join(guides, " or ")
      <> " and in release notes, because the README, the changelog and doc comments show only code of the current version"
    UnsafeOldCodeLink(tag:, path:) ->
      "the tag "
      <> tag
      <> " or the path "
      <> path
      <> " has characters that the check does not give to git (a tag has only letters, digits and . _ -, and a path also /)"
    NotAnOlderRelease(tag:, version:) ->
      "the tag "
      <> tag
      <> " is not a release before "
      <> version
      <> get_release_name(version, project)
      <> ", so use the tested snippet badge for this code"
    MissingFileAtTag(path:, tag:) ->
      "the badge links to "
      <> path
      <> ", which is not a file at the tag "
      <> tag
    OldCodeDiffers(path:, anchor:, tag:, first_difference_line:) ->
      "the code block is not the same as "
      <> path
      <> anchor
      <> " at the tag "
      <> tag
      <> "; the first difference is at line "
      <> to_string(first_difference_line)
    MissingReleaseTag(tag:) ->
      "this block is in the docs of the release "
      <> tag
      <> ", so it is compared with the files at the tag "
      <> tag
      <> ", but that tag is not in this clone; fetch the tags with \"git fetch --tags\" (a shallow clone has none)"
    ReleaseNotBeforeVersion(release:, version:) ->
      "this block is in the docs of the release "
      <> release
      <> ", which is neither "
      <> version
      <> ", the version in gleam.toml, nor a release before it; set the version in gleam.toml to the release that these docs are for"
    MissingFileBadgeHeading(language:) ->
      "this "
      <> language
      <> " code block has no heading with the tested snippet badge directly above it; link it to the file that it copies, or mark it as an illustration with \"```"
      <> language
      <> " illustration\""
      <> get_badge_pointer(project)
    MissingCommandBadgeHeading(language:) ->
      "this "
      <> language
      <> " code block has no heading with the tested snippet badge directly above it; link it to the script that it copies, show only \"gleam add\" and \"gleam deps update\" lines, or mark it as an illustration with \"```"
      <> language
      <> " illustration\""
      <> get_badge_pointer(project)
    MissingOutputBadgeHeading ->
      "this text code block has no heading with the tested snippet badge directly above it; link it to the output file that a test compares with the real output, or mark it as an illustration with \"```text illustration\""
      <> get_badge_pointer(project)
    UnlabelledFence ->
      "this code fence has no language; name the language of the block and prove it, or mark it as an illustration with \"```text illustration\""
      <> get_badge_pointer(project)
    UntestedFile(path:, tested_files:) ->
      "the badge links to "
      <> path
      <> ", which is not under a tested_files path ("
      <> format_paths(tested_files)
      <> "); link to a file that the tests or CI use, and add its path to tested_files in [tools.dream_snippets] in gleam.toml"
      <> get_badge_pointer(project)
    UnknownPackage(package:) ->
      "the package "
      <> package
      <> " is not "
      <> project.name
      <> " and not a key of [dependencies] or [dev-dependencies] in gleam.toml; name only packages that this project uses"
      <> get_badge_pointer(project)
    UnsupportedPackageArgument(argument:) ->
      "the argument "
      <> argument
      <> " is not a package name; a gleam add line holds package names and --dev, and a gleam deps update line holds package names"
      <> get_badge_pointer(project)
    GleamAddWithoutPackage ->
      "this gleam add line names no package; name the packages to add"
      <> get_badge_pointer(project)
    ForeignDependency(package:) ->
      "this dependency line names "
      <> package
      <> ", but a toml block with no badge names only "
      <> project.name
      <> "; link the block to a file that the tests use"
      <> get_badge_pointer(project)
    WrongDependencyRequirement(package:, found:, expected:) ->
      "the requirement of "
      <> package
      <> " is \""
      <> found
      <> "\", but the docs of this release use \""
      <> expected
      <> "\""
      <> get_badge_pointer(project)
  }
}

/// The end of each message about the proof of a block that is not a
/// `gleam` or `diff` block: where the forms of each kind are written.
fn get_badge_pointer(project: Project) -> String {
  "; see " <> project.badge_guide
}

fn format_paths(paths: List(String)) -> String {
  case paths {
    [] -> "none is set"
    _ -> join(paths, ", ")
  }
}

/// The end of each release notes template message: where the template is
/// written.
fn get_template_pointer(project: Project) -> String {
  "; see \"Release notes template\" in " <> project.release_notes_guide
}

fn parse_quoted_section(section: String) -> String {
  "\"## " <> section <> "\""
}

fn format_fence_language(language: String) -> String {
  case language {
    "" -> "a code fence with no language"
    _ -> "a " <> language <> " code fence"
  }
}

fn join_reports(reports: List(Report)) -> Report {
  fold(reports, empty_report(), add_report)
}

fn build_problems_report(problems: List(Problem)) -> Report {
  Report(..empty_report(), problems:)
}

fn build_numbered_lines(text: String, first_number: Int) -> List(Line) {
  text
  |> split("\n")
  |> index_map(fn(line_text, index) {
    create_numbered_line(line_text, index, first_number)
  })
}

fn parse_comment_line(line: Line) -> #(CommentKind, Line) {
  let code = trim_start(line.text)
  let kind = comment_kind(code)
  let prefix_length = get_comment_prefix_length(kind)
  let comment_text = drop_start(code, prefix_length)
  let text = case starts_with(comment_text, " ") {
    True -> drop_start(comment_text, 1)
    False -> comment_text
  }
  #(kind, Line(..line, text:))
}

fn comment_kind(code: String) -> CommentKind {
  case code {
    "/////" <> _ -> NotDocComment
    "////" <> _ -> ModuleComment
    "///" <> _ -> ItemComment
    _ -> NotDocComment
  }
}

fn get_comment_run(run: List(#(CommentKind, Line))) -> Result(List(Line), Nil) {
  case run {
    [#(NotDocComment, _), ..] -> Error(Nil)
    _ -> Ok(list.map(run, get_comment_line))
  }
}

// ---------------------------------------------------------------------------
// Fences
// ---------------------------------------------------------------------------

/// Walks the lines of one document. `above` holds the lines before the
/// current one, nearest first, so that a block can find its heading.
fn scan(
  remaining: List(Line),
  above: List(Line),
  place: ScanPlace,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
  report: Report,
) -> Report {
  case remaining {
    [] -> report
    [line, ..rest] ->
      parse_document_line(
        line,
        rest,
        above,
        place,
        rules,
        file,
        context,
        report,
      )
  }
}

fn parse_document_line(
  line: Line,
  rest: List(Line),
  above: List(Line),
  place: ScanPlace,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
  report: Report,
) -> Report {
  case parse_fence_opener(line.text) {
    None -> {
      let report = add_report(report, validate_prose_line(line, place, file))
      scan(rest, [line, ..above], place, rules, file, context, report)
    }
    Some(opener) -> {
      let #(raw_content, closing, after) = split_fence(opener, rest, [])
      let block =
        FencedBlock(
          opener:,
          opening_line: line.number,
          content: list.map(raw_content, trim_content_indent(_, opener)),
          closing_line: get_closing_line_number(line, raw_content, closing),
          closed: is_some(closing),
        )
      let report =
        add_report(
          report,
          validate_block(block, above, after, rules, file, context),
        )
      let above =
        flatten([
          option_to_list(closing),
          list.reverse(raw_content),
          [line],
          above,
        ])
      scan(after, above, place, rules, file, context, report)
    }
  }
}

fn validate_prose_line(line: Line, place: ScanPlace, file: String) -> Report {
  case place, is_likely_gleam(line.text) {
    InsideExample, True ->
      build_problems_report([
        Problem(file:, line: line.number, reason: HiddenGleamCode("markdown")),
      ])
    _, _ -> empty_report()
  }
}

fn get_closing_line_number(
  opening: Line,
  content: List(Line),
  closing: Option(Line),
) -> Int {
  case closing {
    Some(line) -> line.number
    None -> opening.number + list.length(content) + 1
  }
}

fn parse_fence_opener(text: String) -> Option(FenceOpener) {
  let trimmed = trim_start(text)
  let indent = string.length(text) - string.length(trimmed)
  let backticks = count_leading(trimmed, "`", 0)
  let tildes = count_leading(trimmed, "~", 0)
  find_opening_marker(trimmed, indent, backticks, tildes)
}

fn get_fence_opener(
  trimmed: String,
  indent: Int,
  marker: String,
  length: Int,
) -> Option(FenceOpener) {
  let info = trim(drop_start(trimmed, length))
  case has_backtick_in_info(marker, info) {
    True -> None
    False ->
      Some(FenceOpener(indent:, marker:, length:, kind: get_fence_kind(info)))
  }
}

fn get_language_kind(language: String, rest: List(String)) -> BlockKind {
  case language, rest {
    "gleam", _ -> GleamBlock
    "diff", _ -> DiffBlock
    "markdown", _ | "md", _ -> ExampleDocumentBlock
    _, [mark] if mark == illustration_mark -> IllustrationBlock(language)
    "bash", _ | "sh", _ | "shell", _ | "console", _ -> CommandBlock(language)
    "text", _ -> OutputBlock
    _, _ -> FileBlock(language)
  }
}

fn count_leading(text: String, character: String, count: Int) -> Int {
  case pop_grapheme(text) {
    Ok(#(first, rest)) if first == character ->
      count_leading(rest, character, count + 1)
    Ok(_) | Error(Nil) -> count
  }
}

fn is_fence_closer(text: String, opener: FenceOpener) -> Bool {
  let trimmed = trim(text)
  let run = count_leading(trimmed, opener.marker, 0)
  run >= opener.length && run == string.length(trimmed)
}

/// Splits the lines after an opening fence into the block content, the
/// closing fence (if any) and the lines after it.
fn split_fence(
  opener: FenceOpener,
  lines: List(Line),
  content: List(Line),
) -> #(List(Line), Option(Line), List(Line)) {
  case lines {
    [] -> #(list.reverse(content), None, [])
    [line, ..rest] -> split_fence_at(opener, line, rest, content)
  }
}

fn split_fence_at(
  opener: FenceOpener,
  line: Line,
  rest: List(Line),
  content: List(Line),
) -> #(List(Line), Option(Line), List(Line)) {
  case is_fence_closer(line.text, opener) {
    True -> #(list.reverse(content), Some(line), rest)
    False -> split_fence(opener, rest, [line, ..content])
  }
}

/// Removes up to `indent` leading spaces, as Markdown does for the lines
/// of an indented fence.
fn remove_indent(text: String, indent: Int) -> String {
  drop_start(text, min(indent, count_leading(text, " ", 0)))
}

// ---------------------------------------------------------------------------
// Blocks
// ---------------------------------------------------------------------------

fn validate_block(
  block: FencedBlock,
  above: List(Line),
  after: List(Line),
  rules: DocumentRules,
  file: String,
  context: CheckContext,
) -> Report {
  let unclosed = case block.closed {
    True -> []
    False -> [Problem(file:, line: block.opening_line, reason: UnclosedFence)]
  }
  let linked = fn(kind) {
    validate_linked_block(block, kind, above, after, rules, file, context)
  }
  let report = validate_block_kind(block, above, rules, file, context, linked)
  let text_links =
    find_guide_text_link_problems(after, context.project.guides, file)
  add_report(build_problems_report(append(unclosed, text_links)), report)
}

/// The lines under a block, up to the next heading or code fence, that
/// link to a guide in place of the guide badge (see `is_guide_text_link`).
fn find_guide_text_link_problems(
  after: List(Line),
  guides: List(String),
  file: String,
) -> List(Problem) {
  after
  |> take_while(is_guide_prose)
  |> filter(fn(line) { is_guide_text_link(line.text, guides) })
  |> list.map(fn(line) {
    Problem(file:, line: line.number, reason: GuideTextLink)
  })
}

/// Tells whether a line is a small link line to a guide, as
/// `<sub>📖 [Guide](https://github.com/me/my_app/blob/main/docs/guides/hello.md)</sub>`:
/// it starts with `<sub>📖`, ends with `</sub>`, and links to a path under
/// one of the guide directories.
fn is_guide_text_link(text: String, guides: List(String)) -> Bool {
  let trimmed = trim(text)
  has_guide_wrapper(trimmed) && any(guides, has_guide_link(_, trimmed))
}

/// The problems of a file or command block. A block under a heading with
/// a badge is checked against the file of the badge. A block with no such
/// heading is checked by `shape_problems` when its lines have the shape
/// that the kind can prove with no file: dependency lines for `toml`, and
/// `gleam add` or `gleam deps update` lines for a command.
fn validate_unbadged_block(
  block: FencedBlock,
  kind: BlockKind,
  above: List(Line),
  file: String,
  linked: fn(BlockKind) -> List(Problem),
  shape_problems: fn() -> Result(List(Problem), Nil),
) -> List(Problem) {
  case has_badge_heading(above) {
    True -> linked(kind)
    False ->
      shape_problems()
      |> lazy_unwrap(fn() { build_proof_problem(file, block, kind) })
  }
}

/// Tells whether the heading above a block, with at most one blank line
/// between, has a tested snippet badge or a code at an older release
/// badge, in any form.
fn has_badge_heading(above: List(Line)) -> Bool {
  case find_line_after_blank(above) {
    Some(line) ->
      string.contains(line.text, snippet_badge_marker)
      || string.contains(line.text, old_code_badge_marker)
    None -> False
  }
}

/// The reason of a block of `kind` that has no heading with a badge.
fn find_missing_proof(kind: BlockKind) -> Reason {
  case kind {
    FileBlock(language:) -> MissingFileBadgeHeading(language)
    CommandBlock(language:) -> MissingCommandBadgeHeading(language)
    OutputBlock -> MissingOutputBadgeHeading
    _ -> MissingBadgeHeading
  }
}

fn find_hidden_gleam(
  block: FencedBlock,
  language: String,
  file: String,
) -> List(Problem) {
  case find(block.content, fn(line) { is_likely_gleam(line.text) }) {
    Ok(line) -> [
      Problem(file:, line: line.number, reason: HiddenGleamCode(language)),
    ]
    Error(Nil) -> []
  }
}

/// The problems of a block that is a copy of a file: a `gleam` block, or
/// a file, command or output block with a badge. The heading rules are the
/// same for each kind. A block of another kind than `gleam` must also link
/// to a file of `tested_files`, and its missing heading has its own reason.
fn validate_linked_block(
  block: FencedBlock,
  kind: BlockKind,
  above: List(Line),
  after: List(Line),
  rules: DocumentRules,
  file: String,
  context: CheckContext,
) -> List(Problem) {
  let at_block = fn(reason) {
    Problem(file:, line: block.opening_line, reason:)
  }
  let old_line_below = find_old_source_below(kind, after, file)
  let heading_problems = case find_line_after_blank(above) {
    None -> [at_block(find_missing_proof(kind))]
    Some(line) -> validate_heading(line, block, kind, rules, file, context)
  }
  append(heading_problems, old_line_below)
}

/// The problem of a link of a block of `kind` to `path`: a block of
/// another kind than `gleam` links only to a file of `tested_files`.
fn find_tested_file_reasons(
  kind: BlockKind,
  path: String,
  project: Project,
) -> List(Reason) {
  case kind, is_tested_file(path, project.tested_files) {
    GleamBlock, _ | _, True -> []
    _, False -> [UntestedFile(path:, tested_files: project.tested_files)]
  }
}

/// The nearest line, or the line after one blank line. A second blank
/// line is returned as it is, so the block then has no heading.
fn find_line_after_blank(lines: List(Line)) -> Option(Line) {
  case lines {
    [] -> None
    [line, ..rest] -> find_line_or_next_after_blank(line, rest)
  }
}

fn find_line_or_next_after_blank(line: Line, rest: List(Line)) -> Option(Line) {
  case is_blank(line.text), rest {
    False, _ -> Some(line)
    True, [next, ..] -> Some(next)
    True, [] -> None
  }
}

fn is_blank(text: String) -> Bool {
  trim(text) == ""
}

fn is_old_tested_source_line(text: String) -> Bool {
  string.contains(text, "Tested source")
}

fn find_old_tested_source_line(
  line: Option(Line),
  file: String,
) -> List(Problem) {
  line
  |> option_to_list
  |> filter(fn(found) { is_old_tested_source_line(found.text) })
  |> list.map(fn(found) {
    Problem(file:, line: found.number, reason: OldTestedSourceLine)
  })
}

fn validate_heading(
  heading: Line,
  block: FencedBlock,
  kind: BlockKind,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
) -> List(Problem) {
  let is_old_code = string.contains(heading.text, old_code_badge_marker)
  validate_heading_kind(heading, block, kind, rules, file, context, is_old_code)
}

/// The problems of the badges of an example heading. The problems of the
/// tested snippet badge are at the line of the block, and those of the
/// guide badge at the line of the heading.
fn find_example_heading_problems(
  heading: Line,
  block: FencedBlock,
  kind: BlockKind,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
) -> List(Problem) {
  let parsed =
    parse_example_heading(heading.text)
    |> try(parse_linked_example(_, context))
  validate_example_link(parsed, block, kind, rules, file, context, heading)
}

fn find_example_heading(
  snippet_heading: String,
  guide_badge: GuideBadgeFound,
) -> Result(ExampleHeading, Reason) {
  use snippet_address <- result.map(parse_badge_heading(snippet_heading))
  ExampleHeading(snippet_address:, guide_badge:)
}

/// Reads the last badge of a heading, which has the guide badge alt text.
/// The badge is the address, `guide_badge_image_start`, the alt text, then
/// `guide_badge_title_start` and the title when it has one, and
/// `guide_badge_image_end`. The address, the alt text and the title have
/// no `"`.
fn parse_guide_badge(badge: String) -> GuideBadgeFound {
  let parsed = {
    use before_end <- try(remove_suffix(badge, guide_badge_image_end))
    use #(address, names) <- try(split_once(before_end, guide_badge_image_start))
    let #(alt, title) = split_badge_title(names)
    let parts = [address, alt, option.unwrap(title, "")]
    case is_invalid_badge(address, parts) {
      True -> Error(Nil)
      False -> Ok(GuideBadgeLink(address:, alt:, title:))
    }
  }
  result.unwrap(parsed, BrokenGuideBadge)
}

fn find_other_guide_badge(heading: String) -> GuideBadgeFound {
  case string.contains(heading, guide_badge_marker) {
    True -> BrokenGuideBadge
    False -> NoGuideBadge
  }
}

fn parse_heading_with_badge(
  text: String,
  kind: BadgeKind,
) -> Result(String, Reason) {
  let trimmed = trim(text)
  let hashes = count_leading(trimmed, "#", 0)
  parse_heading_parts(trimmed, hashes, kind)
}

/// Tells whether a trimmed line that starts with `hashes` `#` characters
/// is a Markdown heading: 1 to 6 `#`, then a space.
fn is_heading_line(trimmed: String, hashes: Int) -> Bool {
  is_heading_depth(hashes) && starts_with(drop_start(trimmed, hashes), " ")
}

fn get_badge_end(kind: BadgeKind) -> String {
  case kind {
    SnippetBadge -> badge_end
    DiffBadge -> diff_badge_end
  }
}

fn get_badge_alt(kind: BadgeKind) -> String {
  case kind {
    SnippetBadge -> "Tested snippet"
    DiffBadge -> "Tested diff"
  }
}

fn get_missing_badge_reason(kind: BadgeKind) -> Reason {
  case kind {
    SnippetBadge -> MissingBadgeHeading
    DiffBadge -> MissingDiffBadgeHeading
  }
}

fn get_malformed_badge_reason(kind: BadgeKind) -> Reason {
  case kind {
    SnippetBadge -> MalformedBadge
    DiffBadge -> MalformedDiffBadge
  }
}

fn get_badge_absent_reason(heading: String, kind: BadgeKind) -> Reason {
  case string.contains(heading, get_badge_alt(kind)) {
    True -> get_malformed_badge_reason(kind)
    False -> get_missing_badge_reason(kind)
  }
}

fn get_badge_address(
  parts: List(String),
  hashes: Int,
  kind: BadgeKind,
) -> Result(String, Reason) {
  let badge = list.last(parts) |> result.unwrap("")
  let title =
    parts
    |> take(list.length(parts) - 1)
    |> join(badge_start)
    |> drop_start(hashes)
    |> trim
  use address <- try(
    remove_suffix(badge, get_badge_end(kind))
    |> replace_error(get_badge_mismatch_reason(badge, kind)),
  )
  case is_incomplete_badge(title, address) {
    True -> Error(get_malformed_badge_reason(kind))
    False -> Ok(address)
  }
}

fn get_badge_mismatch_reason(badge: String, kind: BadgeKind) -> Reason {
  case string.contains(badge, "<img") {
    True -> get_malformed_badge_reason(kind)
    False -> get_missing_badge_reason(kind)
  }
}

fn split_anchor(text: String) -> #(String, String) {
  case split_once(text, "#") {
    Ok(#(path, fragment)) -> #(path, "#" <> fragment)
    Error(Nil) -> #(text, "")
  }
}

fn is_repository_path(path: String) -> Bool {
  has_repository_path(path) && all(split(path, "/"), is_path_segment)
}

fn parse_line_range(
  lines: String,
  anchor: String,
) -> Result(LineSelection, Reason) {
  let numbers = case split_once(lines, "-L") {
    Ok(#(start, end)) -> #(parse_line_number(start), parse_line_number(end))
    Error(Nil) -> #(parse_line_number(lines), parse_line_number(lines))
  }
  validate_line_range(numbers, anchor)
}

fn parse_line_number(text: String) -> Result(Int, Nil) {
  use number <- try(parse(text))
  case is_line_number(number, text) {
    True -> Ok(number)
    False -> Error(Nil)
  }
}

/// Checks one snippet link against its block. The tag is checked on its
/// own: it is the tag of the release of the document. The code of that
/// release, the line anchor, the file and the content are checked in
/// order, each only when the one before it passed.
fn validate_link(
  link: SnippetLink,
  block: FencedBlock,
  release: DocumentRelease,
  context: CheckContext,
) -> List(Reason) {
  let tag_problems = case link.tag == release.tag {
    True -> []
    False -> [WrongTag(found: link.tag, expected: release.tag)]
  }
  let content_problems =
    release.code
    |> try(compare_code(link, block, _, context))
    |> result_to_reasons
  append(tag_problems, content_problems)
}

/// Compares a block with the file or line range of its link, read from
/// `code`: the working tree, or the files at a tag.
fn compare_code(
  link: SnippetLink,
  block: FencedBlock,
  code: CodeSource,
  context: CheckContext,
) -> Result(Nil, Reason) {
  use selection <- try(parse_line_selection(link.anchor))
  use source <- try(load_code(code, link.path, context))
  use difference <- try(find_first_block_difference(source, selection, block))
  validate_difference(difference, code, link)
}

/// Reads one file of the code of a release. A path that the check does not
/// give to git (see `is_safe_path`) is not read at a tag.
fn load_code(
  code: CodeSource,
  path: String,
  context: CheckContext,
) -> Result(String, Reason) {
  case code {
    WorkingTree ->
      context.read_source(path)
      |> map_error(fn(error) { get_source_error_reason(path, error) })
    FilesAtTag(tag:) -> {
      use Nil <- try(require(is_safe_path(path), UnsafeOldCodeLink(tag:, path:)))
      use found <- try(
        context.file_at_tag(tag, path) |> map_error(GitUnavailable),
      )
      to_result(found, MissingFileAtTag(path:, tag:))
    }
  }
}

/// Compares a block with the selected lines of a source file. Returns the
/// line in the document of the first difference, or `None` when the block
/// is the same.
fn find_first_block_difference(
  source: String,
  selection: LineSelection,
  block: FencedBlock,
) -> Result(Option(Int), Reason) {
  use expected <- result.map(get_expected_lines(source, selection, block))
  let block_lines = list.map(block.content, get_line_text)
  let actual = case selection {
    WholeFile -> append(block_lines, [""])
    LineRange(..) -> block_lines
  }
  find_first_difference(actual, expected, 0)
  |> option.map(get_document_line(block, _))
}

fn get_source_error_reason(path: String, error: FileError) -> Reason {
  case error {
    Enoent | Eisdir | Enotdir -> MissingFile(path)
    _ -> UnreadableFile(path:, reason: error)
  }
}

/// The lines that the block must have.
///
/// For a line range, they are the lines of that range. For the whole file,
/// they are the file split on each newline, so the last item is the empty
/// text after the final newline; the caller adds an empty item to the
/// block lines to match it. A whole-file block may leave out the leading
/// `////` module comment and the blank line after it: it is compared
/// without them when its first line is not a `////` line.
fn get_expected_lines(
  source: String,
  selection: LineSelection,
  block: FencedBlock,
) -> Result(List(String), Reason) {
  case selection {
    WholeFile -> Ok(get_whole_file_lines(source, block))
    LineRange(start:, end:) -> get_range_lines(source, start, end)
  }
}

fn get_whole_file_lines(source: String, block: FencedBlock) -> List(String) {
  let lines = split(source, "\n")
  case has_module_comment(block) {
    True -> lines
    False -> omit_module_comment(lines)
  }
}

fn has_module_comment(block: FencedBlock) -> Bool {
  case block.content {
    [first, ..] -> starts_with(first.text, "////")
    [] -> False
  }
}

fn omit_module_comment(lines: List(String)) -> List(String) {
  let rest = drop_while(lines, fn(line) { starts_with(line, "////") })
  trim_comment_gap(lines, rest)
}

fn get_range_lines(
  source: String,
  start: Int,
  end: Int,
) -> Result(List(String), Reason) {
  let lines = get_source_lines(source)
  let line_count = list.length(lines)
  case end > line_count {
    True -> Error(LineRangePastEnd(end:, line_count:))
    False -> Ok(lines |> drop(start - 1) |> take(end - start + 1))
  }
}

/// The lines of a file as GitHub numbers them: a final newline does not
/// start another line.
fn get_source_lines(source: String) -> List(String) {
  let content = case ends_with(source, "\n") {
    True -> drop_end(source, 1)
    False -> source
  }
  split(content, "\n")
}

fn find_first_difference(
  actual: List(String),
  expected: List(String),
  index: Int,
) -> Option(Int) {
  case actual, expected {
    [], [] -> None
    [first_actual, ..rest_actual], [first_expected, ..rest_expected]
      if first_actual == first_expected
    -> find_first_difference(rest_actual, rest_expected, index + 1)
    _, _ -> Some(index)
  }
}

fn get_document_line(block: FencedBlock, index: Int) -> Int {
  case drop(block.content, index) {
    [line, ..] -> line.number
    [] -> block.closing_line
  }
}

// ---------------------------------------------------------------------------
// The guide badge
// ---------------------------------------------------------------------------

/// The problems of the guide badge of one example heading. `snippet` is
/// the link of the tested snippet badge of the same heading.
fn find_guide_badge_reasons(
  guide_badge: GuideBadgeFound,
  snippet: SnippetLink,
  rules: DocumentRules,
  context: CheckContext,
) -> List(Reason) {
  case rules.guide_badge, guide_badge {
    GuideBadgeForbidden, NoGuideBadge -> []
    GuideBadgeForbidden, _ -> [GuideBadgeNotAllowed]
    GuideBadgeRequired, NoGuideBadge -> [MissingGuideBadge]
    GuideBadgeRequired, BrokenGuideBadge -> [MalformedGuideBadge]
    GuideBadgeRequired, GuideBadgeLink(address:, alt:, title:) ->
      find_guide_link_reasons(
        address,
        GuideBadgeName(alt:, title:),
        snippet,
        rules.release,
        context,
      )
  }
}

/// Checks a guide badge link. The tag is checked on its own. The path, the
/// anchor, the guide file, the heading of the anchor and the example in the
/// guide are checked in order, each only when the one before it passed.
fn find_guide_link_reasons(
  address: String,
  name: GuideBadgeName,
  snippet: SnippetLink,
  release: DocumentRelease,
  context: CheckContext,
) -> List(Reason) {
  case parse_guide_link(address, context.project.repository) {
    Error(reason) -> [reason]
    Ok(link) ->
      append(
        find_guide_tag_reasons(link, release.tag),
        validate_guide(link, name, snippet, context),
      )
  }
}

fn find_guide_tag_reasons(
  link: GuideLink,
  release_tag: String,
) -> List(Reason) {
  case link.tag == release_tag {
    True -> []
    False -> [WrongGuideTag(found: link.tag, expected: release_tag)]
  }
}

fn result_to_reasons(checked: Result(Nil, Reason)) -> List(Reason) {
  case checked {
    Ok(Nil) -> []
    Error(reason) -> [reason]
  }
}

/// Checks the guide file of a guide badge. When the file can be read, the
/// section of the example and the name of the badge are checked on their
/// own.
fn validate_guide(
  link: GuideLink,
  name: GuideBadgeName,
  snippet: SnippetLink,
  context: CheckContext,
) -> List(Reason) {
  case load_guide(link, context) {
    Error(reason) -> [reason]
    Ok(guide) ->
      append(
        validate_guide_section(guide, link, snippet, context)
          |> result_to_reasons,
        find_guide_name_reasons(guide, link.path, name),
      )
  }
}

fn load_guide(
  link: GuideLink,
  context: CheckContext,
) -> Result(String, Reason) {
  let guides = context.project.guides
  use Nil <- try(require(
    is_guide_path(link.path, guides),
    NotAGuidePath(path: link.path, guides:),
  ))
  use Nil <- try(require(link.anchor != "", MissingGuideAnchor(link.path)))
  context.read_source(link.path)
  |> map_error(fn(error) { get_guide_error_reason(link.path, error) })
}

fn validate_guide_section(
  guide: String,
  link: GuideLink,
  snippet: SnippetLink,
  context: CheckContext,
) -> Result(Nil, Reason) {
  use Nil <- try(require(
    list.contains(get_heading_anchors(guide), parse_anchor(link.anchor)),
    GuideAnchorNotFound(path: link.path, anchor: link.anchor),
  ))
  require(
    has_snippet(guide, snippet.path, context.project.repository),
    ExampleNotInGuide(path: link.path, snippet: snippet.path),
  )
}

/// The problem of the name of a guide badge: its alt text and its title
/// must both be `Guide: ` and the title of the guide.
fn find_guide_name_reasons(
  guide: String,
  path: String,
  name: GuideBadgeName,
) -> List(Reason) {
  case get_guide_title(guide) {
    Error(Nil) -> [UntitledGuide(path)]
    Ok(title) -> validate_guide_name(name, title, path)
  }
}

/// The title of a guide: the text of its first `# ` line outside code
/// fences.
fn get_guide_title(markdown: String) -> Result(String, Nil) {
  build_numbered_lines(markdown, 1)
  |> get_prose_lines([])
  |> find_map(find_guide_heading)
}

fn require(condition: Bool, reason: Reason) -> Result(Nil, Reason) {
  case condition {
    True -> Ok(Nil)
    False -> Error(reason)
  }
}

fn remove_trailing_slashes(path: String) -> String {
  case remove_suffix(path, "/") {
    Ok(shorter) -> remove_trailing_slashes(shorter)
    Error(Nil) -> path
  }
}

fn get_guide_error_reason(path: String, error: FileError) -> Reason {
  case get_source_error_reason(path, error) {
    MissingFile(path:) -> MissingGuideFile(path)
    reason -> reason
  }
}

/// An anchor as the browser shows it can be percent-encoded, for example
/// `caf%C3%A9` for `café`. It is decoded before it is compared.
fn parse_anchor(anchor: String) -> String {
  percent_decode(anchor) |> result.unwrap(anchor)
}

/// Tells whether a document has a heading, outside code fences, with a
/// tested snippet badge that links to `snippet_path` in `repository`. The
/// tag and the line range of the link are not compared.
fn has_snippet(
  text: String,
  snippet_path: String,
  repository: GitHubRepository,
) -> Bool {
  build_numbered_lines(text, 1)
  |> get_prose_lines([])
  |> any(has_link_to_snippet(_, repository, snippet_path))
}

/// The problems of a command block with no badge whose lines are each a
/// `gleam add` or a `gleam deps update` line (blank lines are allowed), or
/// `Error(Nil)` when the block has another line, or no such line.
///
/// Each argument is a package name or, on a `gleam add` line, `--dev`.
/// Each package name is the name of the project or a key of
/// `[dependencies]` or `[dev-dependencies]` in `gleam.toml`, so the reader
/// adds a package that exists and that this project uses. A `gleam add`
/// line names at least one package.
fn find_package_command_problems(
  block: FencedBlock,
  file: String,
  project: Project,
) -> Result(List(Problem), Nil) {
  use commands <- result.map(find_package_commands(block.content))
  commands
  |> flat_map(fn(command) { find_package_command_reasons(command, project) })
  |> list.map(build_line_problem(_, file))
}

fn find_package_commands(
  lines: List(Line),
) -> Result(List(PackageCommand), Nil) {
  let commands =
    lines
    |> filter(has_line_content)
    |> try_map(parse_package_command)
  case commands {
    Ok([]) -> Error(Nil)
    _ -> commands
  }
}

fn parse_package_command(line: Line) -> Result(PackageCommand, Nil) {
  case words(line.text) {
    ["gleam", "add", ..arguments] -> Ok(GleamAdd(line:, arguments:))
    ["gleam", "deps", "update", ..arguments] ->
      Ok(DepsUpdate(line:, arguments:))
    _ -> Error(Nil)
  }
}

fn words(text: String) -> List(String) {
  text
  |> split(" ")
  |> filter(has_content)
}

fn find_package_command_reasons(
  command: PackageCommand,
  project: Project,
) -> List(#(Line, Reason)) {
  let #(line, arguments, flags) = get_command_arguments(command)
  let packages = filter(arguments, is_package_argument(_, flags))
  let empty_add = case command, packages {
    GleamAdd(..), [] -> [GleamAddWithoutPackage]
    _, _ -> []
  }
  packages
  |> filter_map(fn(package) { get_package_reason(package, project) })
  |> append(empty_add)
  |> list.map(build_line_reason(_, line))
}

fn get_package_reason(
  package: String,
  project: Project,
) -> Result(Reason, Nil) {
  let known =
    package == project.name || list.contains(project.dependencies, package)
  validate_package_name(package, known)
}

/// Tells whether a text is a Gleam package name: a lowercase letter, then
/// lowercase letters, digits and `_`.
fn is_package_name(text: String) -> Bool {
  has_lowercase_initial(text) && is_made_of(text, name_characters)
}

/// The problems of a `toml` block with no badge whose lines are dependency
/// lines, or `Error(Nil)` when the block is not a `toml` block or has
/// another line.
///
/// The first line that is not blank is `[dependencies]` or
/// `[dev-dependencies]`. Each other line is blank, one of those two table
/// lines, or `<package> = "<requirement>"`, and the block has at least one
/// requirement. Each package is the package of the project, and its
/// requirement is `>= <release> and < <next major>.0.0`, where `<release>`
/// is the release of the document (see `document_release`). So the notes
/// of `2.0.0` show `>= 2.0.0 and < 3.0.0`, as `gleam add` writes it for
/// that release.
fn find_dependency_problems(
  block: FencedBlock,
  language: String,
  release: DocumentRelease,
  file: String,
  project: Project,
) -> Result(List(Problem), Nil) {
  use lines <- result.map(case language {
    "toml" -> get_dependency_lines(block.content)
    _ -> Error(Nil)
  })
  lines
  |> filter_map(fn(line) { get_dependency_reason(line, release.tag, project) })
  |> list.map(build_line_problem(_, file))
}

fn get_dependency_lines(
  lines: List(Line),
) -> Result(List(DependencyLine), Nil) {
  use parsed <- try(
    lines
    |> filter(has_line_content)
    |> try_map(format_dependency_line),
  )
  let has_requirement = any(parsed, is_dependency)
  case parsed, has_requirement {
    [DependencyTable(..), ..], True -> Ok(parsed)
    _, _ -> Error(Nil)
  }
}

fn format_dependency_line(line: Line) -> Result(DependencyLine, Nil) {
  case trim(line.text) {
    "[dependencies]" | "[dev-dependencies]" -> Ok(DependencyTable(line))
    text -> parse_dependency(text, line)
  }
}

fn parse_quoted_text(value: String) -> Result(String, Nil) {
  use after_quote <- try(remove_prefix(value, "\""))
  use text <- try(remove_suffix(after_quote, "\""))
  case string.contains(text, "\"") {
    True -> Error(Nil)
    False -> Ok(text)
  }
}

fn get_dependency_reason(
  line: DependencyLine,
  release: String,
  project: Project,
) -> Result(#(Line, Reason), Nil) {
  case line {
    DependencyTable(..) -> Error(Nil)
    Dependency(line:, package:, requirement:) ->
      get_requirement_reason(package, requirement, release, project)
      |> result.map(build_line_reason(_, line))
  }
}

fn get_requirement_reason(
  package: String,
  requirement: String,
  release: String,
  project: Project,
) -> Result(Reason, Nil) {
  let expected = format_release_requirement(release)
  validate_requirement(package, requirement, expected, project)
}

// ---------------------------------------------------------------------------
// Code at an older release
// ---------------------------------------------------------------------------

/// The exact text after the link address of a "code at an older release"
/// badge for `tag`, to the end of the heading.
fn get_old_code_badge_end(tag: String) -> String {
  "\"><img align=\"right\" alt=\""
  <> old_code_badge_alt_start
  <> tag
  <> "\" src=\""
  <> old_code_badge_image_start
  <> format_shields_text(tag)
  <> old_code_badge_image_end
  <> "\"></a>"
}

/// A text as a part of a shields.io badge address. shields.io reads a `-`
/// as the end of a part and a `_` as a space, so each one is doubled.
fn format_shields_text(text: String) -> String {
  text
  |> string.replace("-", "--")
  |> string.replace("_", "__")
}

fn parse_old_code_link(
  title: String,
  hashes: Int,
  badge: String,
  repository: GitHubRepository,
) -> Result(SnippetLink, Reason) {
  let title_text = title |> drop_start(hashes) |> trim
  use #(address, _after_address) <- try(
    split_once(badge, "\"")
    |> replace_error(MalformedOldCodeBadge),
  )
  use link <- try(parse_snippet_link(address, repository))
  require(
    title_text != "" && badge == address <> get_old_code_badge_end(link.tag),
    MalformedOldCodeBadge,
  )
  |> result.replace(link)
}

/// The problems of a `gleam` block whose heading has the "code at an older
/// release" badge.
fn find_old_code_reasons(
  heading: Line,
  block: FencedBlock,
  kind: BlockKind,
  rules: DocumentRules,
  context: CheckContext,
) -> List(Reason) {
  case
    rules.old_code,
    parse_old_code_heading(heading.text, context.project.repository)
  {
    OldCodeForbidden, _ -> [OldCodeNotAllowed(context.project.guides)]
    OldCodeAllowed, Error(reason) -> [reason]
    OldCodeAllowed, Ok(link) ->
      append(
        find_tested_file_reasons(kind, link.path, context.project),
        validate_old_code(link, block, rules.release, context)
          |> result_to_reasons,
      )
  }
}

/// Checks a link to code at an older release against its block. The tag
/// and the path, the release of the tag (before the release of the
/// document), the tag in the clone, the line anchor, the file at the tag
/// and the content are checked in order, each only when the one before it
/// passed.
fn validate_old_code(
  link: SnippetLink,
  block: FencedBlock,
  release: DocumentRelease,
  context: CheckContext,
) -> Result(Nil, Reason) {
  let SnippetLink(tag:, path:, anchor: _) = link
  use Nil <- try(require(
    is_safe_tag(tag) && is_safe_path(path),
    UnsafeOldCodeLink(tag:, path:),
  ))
  use Nil <- try(require(
    is_release_before(tag, release.tag),
    NotAnOlderRelease(tag:, version: release.tag),
  ))
  use Nil <- try(require_old_tag(tag, context))
  compare_code(link, block, FilesAtTag(tag), context)
}

fn format_numbered_slug(slug: String, earlier_count: Int) -> String {
  case earlier_count {
    0 -> slug
    _ -> slug <> "-" <> to_string(earlier_count)
  }
}

/// The text of a heading line, without its `#` marks and without a closing
/// run of `#`.
fn get_heading_text(text: String) -> Result(String, Nil) {
  let hashes = count_leading(text, "#", 0)
  let rest = drop_start(text, hashes)
  case is_heading_line(text, hashes) {
    True -> Ok(remove_closing_hashes(trim(rest)))
    False -> Error(Nil)
  }
}

fn remove_closing_hashes(text: String) -> String {
  let hashes = count_leading(string.reverse(text), "#", 0)
  let before = drop_end(text, hashes)
  case has_closing_hashes(hashes, before) {
    True -> trim_end(before)
    False -> text
  }
}

@external(erlang, "dream_snippets_ffi", "keep_slug_characters")
fn omit_non_slug_characters(text: String) -> String

fn remove_inline_marks(text: String) -> String {
  text
  |> remove_html_tags
  |> omit_link_address
  |> split(" ")
  |> list.map(remove_emphasis_underscores)
  |> join(" ")
}

/// Removes each `<tag ...>` and `</tag>`. A `<` that does not start a tag,
/// as in `a < b`, is kept.
fn remove_html_tags(text: String) -> String {
  split(text, "<")
  |> map_after_first(trim_tag)
  |> join("")
}

/// Changes each item of a list but the first one.
fn map_after_first(items: List(String), change: fn(String) -> String) {
  index_map(items, fn(item, index) { apply_after_first(item, index, change) })
}

fn trim_tag(part: String) -> String {
  let is_tag =
    has_initial_character(part, lowercase_letters <> uppercase_letters <> "/")
  case is_tag, split_once(part, ">") {
    True, Ok(#(_tag, after)) -> after
    _, _ -> "<" <> part
  }
}

/// Changes each `[text](address)` to `[text`. The `[` is removed later with
/// the other marks.
fn omit_link_address(text: String) -> String {
  split(text, "](")
  |> map_after_first(trim_address)
  |> join("")
}

fn trim_address(part: String) -> String {
  case split_once(part, ")") {
    Ok(#(_address, after)) -> after
    Error(Nil) -> "](" <> part
  }
}

fn remove_emphasis_underscores(word: String) -> String {
  let leading = count_leading(word, "_", 0)
  let without_leading = drop_start(word, leading)
  let trailing = count_leading(string.reverse(without_leading), "_", 0)
  drop_end(without_leading, trailing)
}

// ---------------------------------------------------------------------------
// Diff blocks
// ---------------------------------------------------------------------------

/// Checks a diff block: its heading and diff badge, the compare link, and
/// that its lines are in the real git diff of the file it names.
fn validate_diff_block(
  block: FencedBlock,
  above: List(Line),
  release: DocumentRelease,
  file: String,
  context: CheckContext,
) -> List(Problem) {
  case find_line_after_blank(above) {
    None -> [
      Problem(file:, line: block.opening_line, reason: MissingDiffBadgeHeading),
    ]
    Some(heading) ->
      find_diff_heading_problems(heading, block, release, file, context)
  }
}

fn find_diff_heading_problems(
  heading: Line,
  block: FencedBlock,
  release: DocumentRelease,
  file: String,
  context: CheckContext,
) -> List(Problem) {
  let link =
    parse_diff_badge_heading(heading.text)
    |> try(validate_diff_address(_, heading))
    |> try(parse_compare_link(_, context.project.repository))
  case link {
    Ok(link) ->
      validate_compare_link(link, block, release, context)
      |> list.map(fn(found) { Problem(file:, line: found.0, reason: found.1) })
    Error(reason) -> [Problem(file:, line: block.opening_line, reason:)]
  }
}

fn is_made_of(text: String, characters: String) -> Bool {
  text
  |> to_graphemes
  |> all(fn(character) { string.contains(characters, character) })
}

/// Checks a compare link against its block. The new tag is checked on its
/// own: it is the tag of the release of the document. The file header, the
/// anchor, the old tag, the code of the release, the diff and the lines are
/// checked in order, each only when the one before it passed. Each problem
/// comes with the line of the document that it is about.
fn validate_compare_link(
  link: CompareLink,
  block: FencedBlock,
  release: DocumentRelease,
  context: CheckContext,
) -> List(#(Int, Reason)) {
  let tag_problems = find_tag_problems(link, release, block)
  let content_problems = case
    validate_diff_content(link, block, release, context)
  {
    Ok(Nil) -> []
    Error(problem) -> [problem]
  }
  append(tag_problems, content_problems)
}

fn validate_diff_content(
  link: CompareLink,
  block: FencedBlock,
  release: DocumentRelease,
  context: CheckContext,
) -> Result(Nil, #(Int, Reason)) {
  let old_tag = link.old_tag
  use #(path, body) <- try(
    parse_diff_file_header(block.content)
    |> map_error(build_block_reason(_, block)),
  )
  use Nil <- try(
    validate_diff_anchor(link, path) |> map_error(build_block_reason(_, block)),
  )
  use Nil <- try(
    require_old_tag(old_tag, context) |> map_error(build_block_reason(_, block)),
  )
  use new_side <- try(release.code |> map_error(build_block_reason(_, block)))
  use diff_text <- try(
    get_release_diff(old_tag, new_side, path, context)
    |> map_error(fn(error) { build_block_reason(GitUnavailable(error), block) }),
  )
  case parse_hunks(diff_text) {
    [] ->
      Error(build_block_reason(NoDiffForPath(path:, old_tag:, new_side:), block))
    hunks -> {
      let line_not_found = DiffLineNotFound(path:, old_tag:, new_side:)
      match_segments(split_diff_segments(body), hunks, line_not_found)
    }
  }
}

/// The git diff of one path from the old tag to the code of a release: the
/// working tree, or the files at its tag.
fn get_release_diff(
  old_tag: String,
  new_side: CodeSource,
  path: String,
  context: CheckContext,
) -> Result(String, GitError) {
  case new_side {
    WorkingTree -> context.diff_from_tag(old_tag, path)
    FilesAtTag(tag:) -> context.diff_between_tags(old_tag, tag, path)
  }
}

/// Reads the `--- a/<path>` and `+++ b/<path>` lines at the start of a diff
/// block, and returns the path and the lines after them.
fn parse_diff_file_header(
  content: List(Line),
) -> Result(#(String, List(Line)), Reason) {
  case content {
    [old_file, new_file, ..body] ->
      get_diff_file_path(old_file.text, new_file.text)
      |> try(fn(path) { require_diff_body(path, body) })
    _ -> Error(MissingDiffFileHeader)
  }
}

fn get_diff_file_path(
  old_file: String,
  new_file: String,
) -> Result(String, Reason) {
  let old_path = remove_prefix(old_file, "--- a/")
  let new_path = remove_prefix(new_file, "+++ b/")
  case old_path, new_path {
    Ok(old_path), Ok(new_path) if old_path == new_path ->
      validate_safe_path(old_path)
    _, _ -> Error(MissingDiffFileHeader)
  }
}

fn validate_safe_path(path: String) -> Result(String, Reason) {
  case is_safe_path(path) {
    True -> Ok(path)
    False -> Error(MissingDiffFileHeader)
  }
}

fn require_diff_body(
  path: String,
  body: List(Line),
) -> Result(#(String, List(Line)), Reason) {
  case body {
    [] -> Error(EmptyDiffBlock)
    _ -> Ok(#(path, body))
  }
}

@external(erlang, "dream_snippets_ffi", "sha256_hex")
fn format_sha256_hex(text: String) -> String

fn validate_diff_anchor(
  link: CompareLink,
  path: String,
) -> Result(Nil, Reason) {
  let digest = get_path_digest(path)
  case link.anchor_digest == digest {
    True -> Ok(Nil)
    False ->
      Error(WrongDiffAnchor(
        path:,
        expected: "#" <> diff_anchor_prefix <> digest,
      ))
  }
}

fn require_old_tag(tag: String, context: CheckContext) -> Result(Nil, Reason) {
  case context.tag_exists(tag) {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(MissingOldTag(tag))
    Error(error) -> Error(GitUnavailable(error))
  }
}

/// Adds one line of a diff to the hunks, which are held last first, each
/// with its lines last first.
fn add_to_hunks(hunks: List(DiffHunk), text: String) -> List(DiffHunk) {
  case is_hunk_header(text), hunks {
    True, _ -> [DiffHunk(header: text, lines: []), ..hunks]
    False, [] -> []
    False, [current, ..rest] -> [
      DiffHunk(..current, lines: [text, ..current.lines]),
      ..rest
    ]
  }
}

fn is_hunk_header(text: String) -> Bool {
  starts_with(text, "@@")
}

/// Splits the lines of a diff block, after its file header, at each `@@`
/// header. Only the first segment can have no header, and it is left out
/// when it is empty.
fn split_diff_segments(body: List(Line)) -> List(DiffSegment) {
  body
  |> fold([], add_to_segments)
  |> list.reverse
  |> list.map(restore_segment_order)
}

fn add_to_segments(
  segments: List(DiffSegment),
  line: Line,
) -> List(DiffSegment) {
  case is_hunk_header(line.text), segments {
    True, _ -> [
      DiffSegment(
        header: Some(line),
        first_line_number: line.number + 1,
        lines: [],
      ),
      ..segments
    ]
    False, [] -> [
      DiffSegment(header: None, first_line_number: line.number, lines: [line]),
    ]
    False, [current, ..rest] -> [
      DiffSegment(..current, lines: [line, ..current.lines]),
      ..rest
    ]
  }
}

/// Finds each segment of a block in the hunks of the real diff, in order.
/// A segment with a header must be in the first later hunk with the same
/// header. A segment with no header can be in any hunk. Its lines must be
/// contiguous within that one hunk. The next segment is looked for in the
/// hunks after it.
fn match_segments(
  segments: List(DiffSegment),
  hunks: List(DiffHunk),
  line_not_found: Reason,
) -> Result(Nil, #(Int, Reason)) {
  case segments {
    [] -> Ok(Nil)
    [segment, ..rest] -> {
      use hunks_after <- try(match_segment(segment, hunks, line_not_found))
      match_segments(rest, hunks_after, line_not_found)
    }
  }
}

fn match_segment(
  segment: DiffSegment,
  hunks: List(DiffHunk),
  line_not_found: Reason,
) -> Result(List(DiffHunk), #(Int, Reason)) {
  let texts = list.map(segment.lines, get_line_text)
  case segment.header {
    None ->
      find_lines(texts, hunks, 0)
      |> map_error(get_missing_line(_, segment, line_not_found))
    Some(header) ->
      match_headed_segment(header, texts, hunks)
      |> map_error(fn(missing) {
        find_headed_segment_problem(segment, header, missing, line_not_found)
      })
  }
}

fn find_headed_segment_problem(
  segment: DiffSegment,
  header: Line,
  missing: Option(Int),
  line_not_found: Reason,
) -> #(Int, Reason) {
  case missing {
    Some(index) -> #(get_line_number_at(segment, index), line_not_found)
    None -> #(header.number, HunkHeaderNotFound(header.text))
  }
}

/// Finds the first hunk with the header, and the lines in it. The error is
/// `None` when no hunk has the header, or the index of the first line that
/// is not in the hunk.
fn match_headed_segment(
  header: Line,
  texts: List(String),
  hunks: List(DiffHunk),
) -> Result(List(DiffHunk), Option(Int)) {
  let from_header = drop_while(hunks, has_different_header(_, header))
  case from_header {
    [] -> Error(None)
    [hunk, ..after] ->
      find_lines(texts, [hunk], 0)
      |> result.replace(after)
      |> map_error(Some)
  }
}

/// A block header matches a real one when it is the same line, or the
/// same `@@ -a,b +c,d @@` part without the function name that git adds.
fn match_header(block_header: String, real_header: String) -> Bool {
  block_header == real_header
  || block_header == parse_header_ranges(real_header)
}

fn parse_header_ranges(header: String) -> String {
  case split_once(drop_start(header, 2), "@@") {
    Ok(#(ranges, _function_name)) -> "@@" <> ranges <> "@@"
    Error(Nil) -> header
  }
}

/// Finds the lines as a contiguous run in one of the hunks, and returns
/// the hunks after that one. When no hunk holds all of them, the error is
/// the index of the first line after the longest run that was found.
fn find_lines(
  texts: List(String),
  hunks: List(DiffHunk),
  best: Int,
) -> Result(List(DiffHunk), Int) {
  case hunks {
    [] -> Error(best)
    [hunk, ..rest] -> find_lines_in_hunk(texts, hunk, rest, best)
  }
}

/// The largest number of leading `needle` lines found in a row anywhere in
/// `haystack`.
fn count_longest_run(
  needle: List(String),
  haystack: List(String),
  best: Int,
) -> Int {
  case haystack {
    [] -> best
    [_, ..rest] ->
      count_longest_run(
        needle,
        rest,
        max(best, count_common_prefix(needle, haystack, 0)),
      )
  }
}

fn count_common_prefix(
  first: List(String),
  second: List(String),
  count: Int,
) -> Int {
  case first, second {
    [first_line, ..first_rest], [second_line, ..second_rest]
      if first_line == second_line
    -> count_common_prefix(first_rest, second_rest, count + 1)
    _, _ -> count
  }
}

fn get_line_number_at(segment: DiffSegment, index: Int) -> Int {
  segment.first_line_number + index
}

fn is_gleam_import(code: String) -> Bool {
  case code {
    "import " <> rest -> is_import_path(rest)
    _ -> False
  }
}

fn is_gleam_function(code: String) -> Bool {
  case code {
    "pub fn " <> rest | "fn " <> rest -> has_function_name(rest)
    _ -> False
  }
}

fn is_gleam_type(code: String) -> Bool {
  case code {
    "pub type " <> rest | "pub opaque type " <> rest | "type " <> rest ->
      has_uppercase_initial(rest) && !string.contains(rest, "=")
    _ -> False
  }
}

fn is_gleam_use(code: String) -> Bool {
  starts_with(code, "use ") && string.contains(code, " <- ")
}

fn has_gleam_pipe(code: String) -> Bool {
  split(code, "|> ")
  |> drop(1)
  |> any(is_module_call)
}

fn is_module_call(code: String) -> Bool {
  let #(module, after_module) =
    get_leading_characters(code, name_characters, "")
  let #(function, after_function) =
    get_leading_characters(drop_start(after_module, 1), name_characters, "")
  has_module_prefix(module, after_module)
  && has_function_call(function, after_function)
}

fn get_leading_characters(
  text: String,
  characters: String,
  taken: String,
) -> #(String, String) {
  case pop_grapheme(text) {
    Ok(#(first, rest)) ->
      get_character_if_in(first, rest, text, characters, taken)
    Error(Nil) -> #(taken, text)
  }
}

fn get_character_if_in(
  first: String,
  rest: String,
  text: String,
  characters: String,
  taken: String,
) -> #(String, String) {
  case string.contains(characters, first) {
    True -> get_leading_characters(rest, characters, taken <> first)
    False -> #(taken, text)
  }
}

fn has_lowercase_initial(text: String) -> Bool {
  has_initial_character(text, lowercase_letters)
}

fn has_uppercase_initial(text: String) -> Bool {
  has_initial_character(text, uppercase_letters)
}

fn has_initial_character(text: String, characters: String) -> Bool {
  case pop_grapheme(text) {
    Ok(#(first, _)) -> string.contains(characters, first)
    Error(Nil) -> False
  }
}

fn option_to_list(value: Option(a)) -> List(a) {
  case value {
    Some(item) -> [item]
    None -> []
  }
}

fn validate_changelog_section(
  section: ChangelogSection,
  file: String,
  context: CheckContext,
) -> Report {
  let rules =
    DocumentRules(
      guide_badge: GuideBadgeForbidden,
      old_code: OldCodeForbidden,
      release: document_release(get_section_version(section.name), context),
    )
  scan(section.lines, [], TopLevel, rules, file, context, empty_report())
}

fn get_heading_line(heading: HeadingLine) -> Int {
  heading.line
}

fn get_comment_kind(classified: #(CommentKind, Line)) -> CommentKind {
  classified.0
}

fn validate_comment_run(
  run: List(Line),
  file: String,
  context: CheckContext,
) -> Report {
  let rules =
    DocumentRules(
      guide_badge: GuideBadgeForbidden,
      old_code: OldCodeForbidden,
      release: document_release(None, context),
    )
  scan(run, [], TopLevel, rules, file, context, empty_report())
}

fn has_content(word: String) -> Bool {
  word != ""
}

fn is_under_tested_path(tested: String, path: String) -> Bool {
  let tested = remove_trailing_slashes(tested)
  path == tested || starts_with(path, tested <> "/")
}

fn build_guide_link(link: SnippetLink) -> GuideLink {
  GuideLink(tag: link.tag, path: link.path, anchor: drop_start(link.anchor, 1))
}

fn is_in_guide_directory(directory: String, path: String) -> Bool {
  starts_with(path, remove_trailing_slashes(directory) <> "/")
}

fn is_same_slug(earlier: String, slug: String) -> Bool {
  earlier == slug
}

fn add_heading_slug(
  seen: List(String),
  slug: String,
) -> #(List(String), String) {
  #(
    [slug, ..seen],
    format_numbered_slug(slug, list.count(seen, is_same_slug(_, slug))),
  )
}

fn trim_unquoted_marks(part: String, index: Int) -> String {
  case index % 2 {
    0 -> remove_inline_marks(part)
    _ -> part
  }
}

fn restore_hunk_order(hunk: DiffHunk) -> DiffHunk {
  DiffHunk(..hunk, lines: list.reverse(hunk.lines))
}

fn build_heading_position(name: String, line: Line) -> #(Int, String) {
  #(line.number, name)
}

fn find_changelog_heading(line: Line) -> Result(#(Int, String), Nil) {
  get_section_name(line.text)
  |> result.map(build_heading_position(_, line))
}

fn add_section_line(
  sections: List(ChangelogSection),
  line: Line,
  headings: List(#(Int, String)),
) -> List(ChangelogSection) {
  add_changelog_line(sections, line, key_find(headings, line.number))
}

fn restore_section_order(section: ChangelogSection) -> ChangelogSection {
  ChangelogSection(..section, lines: list.reverse(section.lines))
}

fn find_version_text(name: String) -> Option(String) {
  parse_version_components(name)
  |> result.replace(name)
  |> from_result
}

fn get_line_text(line: Line) -> String {
  line.text
}

fn has_visible_name(name: String) -> Bool {
  trim(name) != ""
}

fn is_release_date(line: Line, first_section_line: Int) -> Bool {
  is_before_first_section(line, first_section_line)
  && starts_with(line.text, release_date_prefix)
}

fn build_template_entry(
  section: TemplateSection,
  index: Int,
) -> #(Int, TemplateSection) {
  #(index, section)
}

fn is_named_choice(choice: SectionHeading, name: String) -> Bool {
  choice.name == name
}

fn has_named_choice(entry: #(Int, TemplateSection), name: String) -> Bool {
  any({ entry.1 }.choices, is_named_choice(_, name))
}

fn get_template_index(entry: #(Int, TemplateSection)) -> Int {
  entry.0
}

fn is_same_section(earlier: FoundSection, section: FoundSection) -> Bool {
  earlier.place == section.place
}

fn is_at_place(section: FoundSection, entry: #(Int, TemplateSection)) -> Bool {
  section.place == entry.0
}

fn is_missing_section(
  entry: #(Int, TemplateSection),
  found: List(FoundSection),
) -> Bool {
  { entry.1 }.presence == RequiredSection && !any(found, is_at_place(_, entry))
}

fn build_missing_section_problem(
  entry: #(Int, TemplateSection),
  file: String,
) -> Problem {
  Problem(file:, line: 1, reason: get_missing_section_reason(entry.1))
}

fn get_choice_name(choice: SectionHeading) -> String {
  choice.name
}

fn is_before_section_body(line: Line, section: FoundSection) -> Bool {
  line.number <= section.line
}

fn is_section_content(line: Line) -> Bool {
  is_error(find_heading_at(line, "## "))
}

fn get_heading_name(heading: HeadingLine) -> String {
  heading.name
}

fn is_missing_subsection(name: String, present: List(String)) -> Bool {
  !list.contains(present, name)
}

fn get_section_choices(section: TemplateSection) -> List(SectionHeading) {
  section.choices
}

fn get_choice_subsections(choice: SectionHeading) -> List(String) {
  choice.subsections
}

fn create_numbered_line(
  line_text: String,
  index: Int,
  first_number: Int,
) -> Line {
  Line(number: first_number + index, text: line_text)
}

fn get_comment_line(classified: #(CommentKind, Line)) -> Line {
  classified.1
}

fn trim_content_indent(content_line: Line, opener: FenceOpener) -> Line {
  Line(..content_line, text: remove_indent(content_line.text, opener.indent))
}

fn is_guide_prose(line: Line) -> Bool {
  is_error(get_heading_text(trim_start(line.text)))
  && is_none(parse_fence_opener(line.text))
}

fn has_guide_link(directory: String, trimmed: String) -> Bool {
  let directory = remove_trailing_slashes(directory) <> "/"
  string.contains(trimmed, "](" <> directory)
  || string.contains(trimmed, "/" <> directory)
}

fn build_proof_problem(
  file: String,
  block: FencedBlock,
  kind: BlockKind,
) -> List(Problem) {
  [
    Problem(file:, line: block.opening_line, reason: find_missing_proof(kind)),
  ]
}

fn build_linked_example(
  link: SnippetLink,
  example: ExampleHeading,
) -> #(ExampleHeading, SnippetLink) {
  #(example, link)
}

fn parse_linked_example(
  example: ExampleHeading,
  context: CheckContext,
) -> Result(#(ExampleHeading, SnippetLink), Reason) {
  parse_snippet_link(example.snippet_address, context.project.repository)
  |> result.map(build_linked_example(_, example))
}

fn find_guide_heading(line: Line) -> Result(String, Nil) {
  case starts_with(line.text, "# ") {
    True -> get_heading_text(line.text)
    False -> Error(Nil)
  }
}

fn is_snippet_path(link: SnippetLink, snippet_path: String) -> Bool {
  link.path == snippet_path
}

fn has_link_to_snippet(
  line: Line,
  repository: GitHubRepository,
  snippet_path: String,
) -> Bool {
  parse_badge_heading(line.text)
  |> try(parse_snippet_link(_, repository))
  |> result.map(is_snippet_path(_, snippet_path))
  |> result.unwrap(False)
}

fn build_line_problem(found: #(Line, Reason), file: String) -> Problem {
  let #(line, reason) = found
  Problem(file:, line: line.number, reason:)
}

fn has_line_content(line: Line) -> Bool {
  !is_blank(line.text)
}

fn is_package_argument(argument: String, flags: List(String)) -> Bool {
  !list.contains(flags, argument)
}

fn build_line_reason(reason: Reason, line: Line) -> #(Line, Reason) {
  #(line, reason)
}

fn is_dependency(line: DependencyLine) -> Bool {
  case line {
    Dependency(..) -> True
    DependencyTable(..) -> False
  }
}

fn apply_after_first(
  item: String,
  index: Int,
  change: fn(String) -> String,
) -> String {
  case index {
    0 -> item
    _ -> change(item)
  }
}

fn validate_diff_address(
  address: String,
  heading: Line,
) -> Result(String, Reason) {
  require(
    !string.contains(heading.text, old_code_badge_marker),
    OldCodeBadgeWithOtherBadge,
  )
  |> result.replace(address)
}

fn build_block_reason(reason: Reason, block: FencedBlock) -> #(Int, Reason) {
  #(block.opening_line, reason)
}

fn restore_segment_order(segment: DiffSegment) -> DiffSegment {
  DiffSegment(..segment, lines: list.reverse(segment.lines))
}

fn get_missing_line(
  index: Int,
  segment: DiffSegment,
  line_not_found: Reason,
) -> #(Int, Reason) {
  #(get_line_number_at(segment, index), line_not_found)
}

fn has_different_header(hunk: DiffHunk, header: Line) -> Bool {
  !match_header(header.text, hunk.header)
}

fn parse_old_code_badge(
  trimmed: String,
  hashes: Int,
  repository: GitHubRepository,
) -> Result(SnippetLink, Reason) {
  case is_heading_line(trimmed, hashes), split(trimmed, badge_start) {
    False, _ -> Error(MalformedOldCodeBadge)
    True, [_no_badge] -> Error(MalformedOldCodeBadge)
    True, [title, badge] ->
      parse_old_code_link(title, hashes, badge, repository)
    True, _ -> Error(OldCodeBadgeWithOtherBadge)
  }
}

fn has_comparable_tags(old_tag: String, new_tag: String) -> Bool {
  is_safe_tag(old_tag) && is_safe_tag(new_tag)
}

fn is_comparison(
  old_tag: String,
  new_tag: String,
  anchor_digest: String,
) -> Bool {
  has_comparable_tags(old_tag, new_tag) && anchor_digest != ""
}

fn has_tag_characters(tag: String) -> Bool {
  tag != "" && is_made_of(tag, tag_characters)
}

fn is_single_revision(tag: String) -> Bool {
  !starts_with(tag, "-") && !string.contains(tag, "..")
}

fn has_path_characters(path: String) -> Bool {
  is_made_of(path, path_characters) && !starts_with(path, "-")
}

fn is_gleam_definition(code: String) -> Bool {
  is_gleam_import(code) || is_gleam_declaration(code)
}

fn is_gleam_declaration(code: String) -> Bool {
  is_gleam_function(code) || is_gleam_type(code)
}

fn is_gleam_expression(code: String) -> Bool {
  is_gleam_use(code) || has_gleam_expression(code)
}

fn has_gleam_expression(code: String) -> Bool {
  starts_with(code, "let assert ") || has_gleam_pipe(code)
}

fn split_version(text: String) -> #(String, Option(String)) {
  case split_once(text, "-") {
    Ok(#(core, pre_release_text)) -> #(core, Some(pre_release_text))
    Error(Nil) -> #(text, None)
  }
}

fn parse_identifier_kind(
  text: String,
  is_identifier: Bool,
) -> Result(PreReleaseIdentifier, Nil) {
  case is_identifier, is_made_of(text, digit_characters) {
    False, _ -> Error(Nil)
    True, True -> parse_version_number(text) |> result.map(NumericIdentifier)
    True, False -> Ok(AlphanumericIdentifier(text))
  }
}

fn is_version_number(number: Int, text: String) -> Bool {
  number >= 0 && to_string(number) == text
}

fn is_line_number(number: Int, text: String) -> Bool {
  number > 0 && to_string(number) == text
}

fn get_comment_prefix_length(kind: CommentKind) -> Int {
  case kind {
    ModuleComment -> 4
    ItemComment -> 3
    NotDocComment -> 0
  }
}

fn find_opening_marker(
  trimmed: String,
  indent: Int,
  backticks: Int,
  tildes: Int,
) -> Option(FenceOpener) {
  case backticks >= 3, tildes >= 3 {
    True, _ -> get_fence_opener(trimmed, indent, "`", backticks)
    _, True -> get_fence_opener(trimmed, indent, "~", tildes)
    False, False -> None
  }
}

fn has_backtick_in_info(marker: String, info: String) -> Bool {
  marker == "`" && string.contains(info, "`")
}

fn validate_block_kind(
  block: FencedBlock,
  above: List(Line),
  rules: DocumentRules,
  file: String,
  context: CheckContext,
  linked: fn(BlockKind) -> List(Problem),
) -> Report {
  case block.opener.kind {
    GleamBlock ->
      Report(..build_problems_report(linked(GleamBlock)), blocks_checked: 1)
    DiffBlock ->
      Report(
        ..build_problems_report(validate_diff_block(
          block,
          above,
          rules.release,
          file,
          context,
        )),
        diff_blocks_checked: 1,
      )
    ExampleDocumentBlock ->
      scan(
        block.content,
        [],
        InsideExample,
        rules,
        file,
        context,
        empty_report(),
      )
    FileBlock(language:) ->
      Report(
        ..build_problems_report(
          validate_unbadged_block(
            block,
            FileBlock(language),
            above,
            file,
            linked,
            fn() {
              find_dependency_problems(
                block,
                language,
                rules.release,
                file,
                context.project,
              )
            },
          ),
        ),
        file_blocks_checked: 1,
      )
    CommandBlock(language:) ->
      Report(
        ..build_problems_report(
          validate_unbadged_block(
            block,
            CommandBlock(language),
            above,
            file,
            linked,
            fn() { find_package_command_problems(block, file, context.project) },
          ),
        ),
        command_blocks_checked: 1,
      )
    OutputBlock ->
      Report(
        ..build_problems_report(linked(OutputBlock)),
        output_blocks_checked: 1,
      )
    IllustrationBlock(language:) ->
      Report(
        ..build_problems_report(find_hidden_gleam(
          block,
          language <> " " <> illustration_mark,
          file,
        )),
        illustration_blocks: 1,
      )
    UnlabelledBlock ->
      build_problems_report([
        Problem(file:, line: block.opening_line, reason: UnlabelledFence),
      ])
  }
}

fn has_guide_wrapper(trimmed: String) -> Bool {
  starts_with(trimmed, guide_text_link_start) && ends_with(trimmed, "</sub>")
}

fn find_old_source_below(
  kind: BlockKind,
  after: List(Line),
  file: String,
) -> List(Problem) {
  case kind {
    GleamBlock ->
      find_old_tested_source_line(find_line_after_blank(after), file)
    _ -> []
  }
}

fn validate_heading_kind(
  heading: Line,
  block: FencedBlock,
  kind: BlockKind,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
  is_old_code: Bool,
) -> List(Problem) {
  case is_old_tested_source_line(heading.text), is_old_code {
    True, _ -> [
      Problem(file:, line: heading.number, reason: OldTestedSourceLine),
    ]
    False, True ->
      find_old_code_reasons(heading, block, kind, rules, context)
      |> list.map(fn(reason) {
        Problem(file:, line: block.opening_line, reason:)
      })
    False, False ->
      find_example_heading_problems(heading, block, kind, rules, file, context)
  }
}

fn validate_example_link(
  parsed: Result(#(ExampleHeading, SnippetLink), Reason),
  block: FencedBlock,
  kind: BlockKind,
  rules: DocumentRules,
  file: String,
  context: CheckContext,
  heading: Line,
) -> List(Problem) {
  case parsed {
    Error(MissingBadgeHeading) -> [
      Problem(file:, line: block.opening_line, reason: find_missing_proof(kind)),
    ]
    Error(reason) -> [Problem(file:, line: block.opening_line, reason:)]
    Ok(#(example, link)) ->
      append(
        list.map(
          append(
            find_tested_file_reasons(kind, link.path, context.project),
            validate_link(link, block, rules.release, context),
          ),
          Problem(file:, line: block.opening_line, reason: _),
        ),
        list.map(
          find_guide_badge_reasons(example.guide_badge, link, rules, context),
          Problem(file:, line: heading.number, reason: _),
        ),
      )
  }
}

fn split_badge_title(names: String) -> #(String, Option(String)) {
  case split_once(names, guide_badge_title_start) {
    Ok(#(alt, title)) -> #(alt, Some(title))
    Error(Nil) -> #(names, None)
  }
}

fn is_invalid_badge(address: String, parts: List(String)) -> Bool {
  address == "" || any(parts, string.contains(_, "\""))
}

fn parse_heading_parts(
  trimmed: String,
  hashes: Int,
  kind: BadgeKind,
) -> Result(String, Reason) {
  case is_heading_line(trimmed, hashes), split(trimmed, badge_start) {
    False, _ -> Error(get_missing_badge_reason(kind))
    True, [_no_badge] -> Error(get_badge_absent_reason(trimmed, kind))
    True, parts -> get_badge_address(parts, hashes, kind)
  }
}

fn is_heading_depth(hashes: Int) -> Bool {
  hashes >= 1 && hashes <= 6
}

fn is_incomplete_badge(title: String, address: String) -> Bool {
  title == "" || is_invalid_address(address)
}

fn is_invalid_address(address: String) -> Bool {
  address == "" || string.contains(address, "\"")
}

fn has_repository_path(path: String) -> Bool {
  path != "" && !string.contains(path, "?")
}

fn is_path_segment(segment: String) -> Bool {
  case segment {
    "" | "." | ".." -> False
    _ -> True
  }
}

fn validate_line_range(
  numbers: #(Result(Int, Nil), Result(Int, Nil)),
  anchor: String,
) -> Result(LineSelection, Reason) {
  case numbers {
    #(Ok(start), Ok(end)) if start > end ->
      Error(ReversedLineRange(start:, end:))
    #(Ok(start), Ok(end)) -> Ok(LineRange(start:, end:))
    _ -> Error(MalformedLineRange(anchor))
  }
}

fn validate_difference(
  difference: Option(Int),
  code: CodeSource,
  link: SnippetLink,
) -> Result(Nil, Reason) {
  case difference, code {
    None, _ -> Ok(Nil)
    Some(line), WorkingTree ->
      Error(BlockDiffers(
        path: link.path,
        anchor: link.anchor,
        first_difference_line: line,
      ))
    Some(line), FilesAtTag(tag:) ->
      Error(OldCodeDiffers(
        path: link.path,
        anchor: link.anchor,
        tag:,
        first_difference_line: line,
      ))
  }
}

fn trim_comment_gap(lines: List(String), rest: List(String)) -> List(String) {
  case list.length(rest) == list.length(lines), rest {
    True, _ -> lines
    False, ["", ..after_blank] -> after_blank
    False, _ -> rest
  }
}

fn validate_guide_name(
  name: GuideBadgeName,
  title: String,
  path: String,
) -> List(Reason) {
  let expected = guide_badge_name_start <> title
  case is_guide_name(name, expected) {
    True -> []
    False -> [WrongGuideBadgeName(path:, expected:)]
  }
}

fn is_guide_name(name: GuideBadgeName, expected: String) -> Bool {
  name.alt == expected && name.title == Some(expected)
}

fn get_command_arguments(
  command: PackageCommand,
) -> #(Line, List(String), List(String)) {
  case command {
    GleamAdd(line:, arguments:) -> #(line, arguments, ["--dev"])
    DepsUpdate(line:, arguments:) -> #(line, arguments, [])
  }
}

fn validate_package_name(package: String, known: Bool) -> Result(Reason, Nil) {
  case is_package_name(package), known {
    False, _ -> Ok(UnsupportedPackageArgument(package))
    True, False -> Ok(UnknownPackage(package))
    True, True -> Error(Nil)
  }
}

fn parse_dependency(text: String, line: Line) -> Result(DependencyLine, Nil) {
  use #(package, value) <- try(split_once(text, " = "))
  use requirement <- try(parse_quoted_text(value))
  case is_package_name(package) {
    True -> Ok(Dependency(line:, package:, requirement:))
    False -> Error(Nil)
  }
}

fn validate_requirement(
  package: String,
  requirement: String,
  expected: String,
  project: Project,
) -> Result(Reason, Nil) {
  case package == project.name, requirement == expected {
    False, _ -> Ok(ForeignDependency(package))
    True, False ->
      Ok(WrongDependencyRequirement(package:, found: requirement, expected:))
    True, True -> Error(Nil)
  }
}

fn has_closing_hashes(hashes: Int, before: String) -> Bool {
  hashes > 0 && has_hash_boundary(before)
}

fn has_hash_boundary(before: String) -> Bool {
  before == "" || ends_with(before, " ")
}

fn find_tag_problems(
  link: CompareLink,
  release: DocumentRelease,
  block: FencedBlock,
) -> List(#(Int, Reason)) {
  case link.new_tag == release.tag {
    True -> []
    False -> [
      #(
        block.opening_line,
        WrongNewTag(found: link.new_tag, expected: release.tag),
      ),
    ]
  }
}

fn find_lines_in_hunk(
  texts: List(String),
  hunk: DiffHunk,
  rest: List(DiffHunk),
  best: Int,
) -> Result(List(DiffHunk), Int) {
  let matched = count_longest_run(texts, hunk.lines, 0)
  case matched == list.length(texts) {
    True -> Ok(rest)
    False -> find_lines(texts, rest, max(best, matched))
  }
}

fn is_import_path(rest: String) -> Bool {
  let #(module, after) =
    get_leading_characters(rest, module_path_characters, "")
  has_lowercase_initial(module) && { has_import_separator(module, after) }
}

fn has_import_separator(module: String, after: String) -> Bool {
  string.contains(module, "/") || starts_with(after, ".{")
}

fn has_function_name(rest: String) -> Bool {
  let #(name, after) = get_leading_characters(rest, name_characters, "")
  has_lowercase_initial(name) && starts_with(after, "(")
}

fn has_function_call(function: String, after_function: String) -> Bool {
  has_lowercase_initial(function) && starts_with(after_function, "(")
}

fn has_module_prefix(module: String, after_module: String) -> Bool {
  has_lowercase_initial(module) && starts_with(after_module, ".")
}

fn is_before_first_section(line: Line, first_section_line: Int) -> Bool {
  line.number > 1 && line.number < first_section_line
}
