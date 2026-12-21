//// Checks that every code block in the docs of a Gleam project is proven:
//// each Gleam block matches a tested snippet file, and each other block is
//// proven in the way that fits its kind (see `dream_snippets/check`).
////
//// Run it from the project root:
////
//// ### Run the check <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/scripts/check.sh#L10"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
////
//// ```bash
//// gleam run -m dream_snippets
//// ```
////
//// It prints one line for each problem, as `file:line: reason`, sorted by
//// file and line, then a summary line, for example
//// `12 blocks and 0 diff blocks checked in 9 files, 0 problems; 1 file block, 3 command blocks and 4 output blocks checked; 0 illustration blocks`. It stops
//// with exit code 1 when it finds a problem or cannot run. It never uses the
//// network: a badge link is changed to a local path and the file is read
//// from the working tree. For a `diff` block it runs `git diff` in the
//// project root, and for code at an older release it runs `git ls-tree`
//// and `git show` there.
////
//// The rules are in `dream_snippets/check`. The settings, read from the
//// `gleam.toml` of the project, are in `dream_snippets/config`.

import dream_errors.{Failed, Invalid, NotFound}
import dream_snippets/check.{
  type CheckContext, type DocumentKind, type Project, type Report, type Version,
  Changelog, CheckContext, GleamSource, InvalidReleasePath, MarkdownDocument,
  MisnamedReleaseNotes, Problem, ReleaseNotes, Report, add_report, empty_report,
  format_one_line, format_problem, is_checked_release_notes,
  parse_release_notes_version, sort_problems, validate_changelog,
  validate_gleam_source, validate_markdown, validate_readme,
}
import dream_snippets/config.{
  type CheckedRoot, type Config, type ConfigError, MayBeMissing, MustExist,
  gleam_toml_path, parse,
}
import dream_snippets/git.{
  Git, get_diff_between_tags, get_diff_from_tag, get_tag_status,
  load_file_at_tag,
}
import gleam/int.{min}
import gleam/io.{println, println_error}
import gleam/list.{
  append, contains, each, filter, flatten, fold, length, map, sort, try_map,
}
import gleam/result
import gleam/string.{compare, ends_with}
import simplifile.{
  type FileError, describe_error, is_directory, read, read_directory,
}

/// Directory names that are never walked inside a checked root. They hold
/// build output and downloaded dependencies (for example
/// `examples/tasks/deps/` and `examples/simple/build/packages/`), whose
/// docs belong to other projects.
const skipped_directory_names = ["build", "deps", "_build", "node_modules"]

/// The path of the root README, relative to the project root. Its example
/// headings carry the guide badge.
const readme_path = "README.md"

/// An error that stops the check before it can report.
pub type CheckError {
  /// `gleam.toml` cannot be used.
  InvalidConfig(error: ConfigError)
  /// A path could not be looked at, or a directory could not be listed.
  ListFailed(path: String, reason: FileError)
  /// A document could not be read.
  ReadFailed(path: String, reason: FileError)
  /// A root that `[tools.dream_snippets]` sets does not exist.
  MissingRoot(path: String)
}

/// The result of checking a project: the project, the report of all its
/// documents, and the number of files that were checked.
pub type ProjectReport {
  /// Pair the project settings with the combined report and document count.
  ProjectReport(project: Project, report: Report, file_count: Int)
}

/// What the command prints, and the status it stops with.
pub type Output {
  /// Keep regular messages separate from diagnostic text and the exit status.
  Output(
    standard_output: List(String),
    standard_error: List(String),
    exit_status: Int,
  )
}

/// Checks the docs of the project in the current directory, prints each
/// problem and a summary, and stops with exit code 1 if there is a problem
/// or an error, so that `make` targets, hooks and CI fail too.
///
/// ## Examples
///
/// ### Run the check from a module of your project <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_main.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets
///
/// pub fn main() -> Nil {
///   // Prints each problem and the summary line, and stops with exit status 1
///   // when there is a problem.
///   dream_snippets.main()
/// }
/// ```
pub fn main() -> Nil {
  let result = output(validate_project("."))
  each(result.standard_output, println)
  each(result.standard_error, println_error)
  exit(result.exit_status)
}

/// Checks every document of a project.
///
/// It reads the configuration from `gleam.toml` (see `config.parse`),
/// lists the files of the checked roots, and checks each one. Snippet files
/// are read from the working tree, and git runs in `directory` for the
/// diff blocks.
///
/// ## Parameters
///
/// - `directory`: the project root, for example `"."`
///
/// ## Returns
///
/// The project, the merged report, and the number of files checked. The
/// paths in the problems are relative to `directory`.
///
/// ## Examples
///
/// ### Check a project and print its summary <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_project.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets.{validate_project}
///
/// pub fn summary_of(directory: String) -> List(String) {
///   let output = dream_snippets.output(validate_project(directory))
///   output.standard_output
/// }
/// ```
///
/// ## Errors
///
/// `InvalidConfig` when `gleam.toml` cannot be used, `MissingRoot` when a
/// configured root does not exist, and `ListFailed` or `ReadFailed` when a
/// path cannot be listed or read.
pub fn validate_project(
  directory: String,
) -> Result(ProjectReport, CheckError) {
  use gleam_toml <- result.try(load_document(directory, gleam_toml_path))
  use configuration <- result.try(
    parse(gleam_toml) |> result.map_error(InvalidConfig),
  )
  use files <- result.try(find_checked_files(directory, configuration))
  let repository = Git(program: "git", directory:)
  let context =
    CheckContext(
      project: configuration.project,
      checked_from_version: configuration.checked_from_version,
      read_source: load_source_file(_, directory),
      tag_exists: fn(tag) { get_tag_status(repository, tag) },
      diff_from_tag: fn(tag, path) { get_diff_from_tag(repository, tag, path) },
      diff_between_tags: fn(old_tag, new_tag, path) {
        get_diff_between_tags(repository, old_tag, new_tag, path)
      },
      file_at_tag: fn(tag, path) { load_file_at_tag(repository, tag, path) },
    )
  use reports <- result.try(
    try_map(files, fn(file) { validate_file(directory, file, context) }),
  )
  Ok(ProjectReport(
    project: configuration.project,
    report: fold(reports, empty_report(), add_report),
    file_count: length(files),
  ))
}

/// Turns the result of `validate_project` into what the command prints and
/// its exit status.
///
/// For a report, the standard output is one line for each problem (see
/// `check.format_problem`), sorted by file and line, then the summary
/// line (see `check.summary`). The exit status is 0 with no problems and 1
/// otherwise. For an error, the standard error is one line,
/// `error: <description>`, and the exit status is 1.
///
/// ## Examples
///
/// ### Turn an error into the command output <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_output.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets.{type Output, MissingRoot, output}
///
/// pub fn output_of_missing_root() -> Output {
///   // Returns Output(
///   //   standard_output: [],
///   //   standard_error: [
///   //     "error: docs is set in [tools.dream_snippets] in gleam.toml, but it does not exist",
///   //   ],
///   //   exit_status: 1,
///   // )
///   output(Error(MissingRoot("docs")))
/// }
/// ```
pub fn output(result: Result(ProjectReport, CheckError)) -> Output {
  case result {
    Ok(project_report) -> report_output(project_report)
    Error(error) ->
      Output(
        standard_output: [],
        standard_error: ["error: " <> format_error(error)],
        exit_status: 1,
      )
  }
}

/// Describes an error that stops the check, in one line (see
/// `check.format_one_line`).
///
/// ## Examples
///
/// ### Describe an error that stops the check <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_describe_check_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_snippets.{MissingRoot, format_error}
///
/// pub fn missing_root_message() -> String {
///   // Returns "examples is set in [tools.dream_snippets] in gleam.toml, but it does not exist"
///   format_error(MissingRoot("examples"))
/// }
/// ```
pub fn format_error(error: CheckError) -> String {
  format_one_line(format_error_detail(error))
}

/// Distinguish a missing document root from unreadable files or invalid settings.
///
/// ## Example
///
/// ### Keep the CheckError cause <a href="https://github.com/TrustBound/dream_snippets/blob/2.0.0/test/snippets/doc_check_error_to_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_errors.{NotFound}
/// import dream_snippets.{MissingRoot, check_error_to_error}
///
/// pub fn check_missing_root() -> Bool {
///   let cause = MissingRoot("docs")
///   check_error_to_error(cause) == NotFound("Missing document root", cause)
/// }
/// ```
pub fn check_error_to_error(
  cause: CheckError,
) -> dream_errors.Error(CheckError) {
  case cause {
    InvalidConfig(_) -> Invalid("Invalid project settings", cause)
    MissingRoot(_) -> NotFound("Missing document root", cause)
    ListFailed(..) | ReadFailed(..) ->
      Failed("Cannot read project files", cause)
  }
}

fn exit(status: Int) -> Nil {
  case status {
    0 -> Nil
    _ -> halt(status)
  }
}

@external(erlang, "erlang", "halt")
fn halt(status: Int) -> Nil

fn report_output(project_report: ProjectReport) -> Output {
  let ProjectReport(project:, report:, file_count:) = project_report
  let problems = sort_problems(report.problems)
  let problem_lines =
    map(problems, fn(problem) { format_problem(problem, project) })
  let summary = check.summary(report, file_count)
  Output(
    standard_output: append(problem_lines, [summary]),
    standard_error: [],
    exit_status: min(length(problems), 1),
  )
}

fn format_error_detail(error: CheckError) -> String {
  case error {
    InvalidConfig(error:) -> config.format_error(error)
    ListFailed(path:, reason:) ->
      "Cannot list " <> path <> ": " <> describe_error(reason)
    ReadFailed(path:, reason:) ->
      "Cannot read " <> path <> ": " <> describe_error(reason)
    MissingRoot(path:) ->
      path
      <> " is set in [tools.dream_snippets] in gleam.toml, but it does not exist"
  }
}

fn join(directory: String, path: String) -> String {
  directory <> "/" <> path
}

fn load_document(
  directory: String,
  path: String,
) -> Result(String, CheckError) {
  load_source_file(path, directory)
  |> result.map_error(ReadFailed(path, _))
}

fn validate_file(
  directory: String,
  file: #(String, DocumentKind),
  context: CheckContext,
) -> Result(Report, CheckError) {
  let #(path, kind) = file
  use text <- result.map(load_document(directory, path))
  validate_document(kind, path, text, context)
}

/// Checks a Markdown document. The root README also has the guide badge
/// rules (see `check.validate_readme`).
fn validate_markdown_file(
  path: String,
  text: String,
  context: CheckContext,
) -> Report {
  case path == readme_path {
    True -> validate_readme(path, text, context)
    False -> validate_markdown(path, text, context)
  }
}

/// Checks the code blocks of release notes, and that they follow the
/// release notes template. A file whose name is not `release-<version>.md`
/// gets only one problem at line 1, because its version is not known.
fn validate_release_notes(
  path: String,
  text: String,
  context: CheckContext,
) -> Report {
  case parse_release_notes_version(path) {
    Ok(_version) -> check.validate_release_notes(path, text, context)
    Error(InvalidReleasePath(file)) ->
      Report(..empty_report(), problems: [
        Problem(file:, line: 1, reason: MisnamedReleaseNotes),
      ])
  }
}

// ---------------------------------------------------------------------------
// Files
// ---------------------------------------------------------------------------

fn find_checked_files(
  directory: String,
  configuration: Config,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  configuration.roots
  |> try_map(fn(root) {
    find_root_files(directory, root, configuration.checked_from_version)
  })
  |> result.map(flatten)
}

fn find_root_files(
  directory: String,
  root: CheckedRoot,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  use directory_found <- result.try(load_directory_status(directory, root.path))
  case directory_found {
    True ->
      walk_directory(directory, root.path, root.kind, checked_from_version)
    False -> find_root_file(directory, root, checked_from_version)
  }
}

/// A root that is a file. A release notes file follows the rules of a file
/// in a directory root: it is skipped when its version is before
/// `checked_from_version`. It is kept when its name has no version, so that
/// `validate_release_notes` reports the name.
fn find_root_file(
  directory: String,
  root: CheckedRoot,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  use is_file <- result.try(
    simplifile.is_file(join(directory, root.path))
    |> result.map_error(ListFailed(root.path, _)),
  )
  find_configured_files(is_file, root, checked_from_version)
}

fn find_root_documents(
  root: CheckedRoot,
  checked_from_version: Version,
) -> List(#(String, DocumentKind)) {
  let in_scope = is_root_in_scope(root, checked_from_version)
  case in_scope {
    True -> [#(root.path, root.kind)]
    False -> []
  }
}

fn load_directory_status(
  directory: String,
  path: String,
) -> Result(Bool, CheckError) {
  is_directory(join(directory, path))
  |> result.map_error(ListFailed(path, _))
}

fn walk_directory(
  directory: String,
  path: String,
  kind: DocumentKind,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  use names <- result.try(
    read_directory(join(directory, path))
    |> result.map_error(ListFailed(path, _)),
  )
  names
  |> filter(is_checked_entry)
  |> sort(compare)
  |> try_map(walk_child(_, directory, path, kind, checked_from_version))
  |> result.map(flatten)
}

fn walk_entry(
  directory: String,
  path: String,
  kind: DocumentKind,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  use directory_found <- result.try(load_directory_status(directory, path))
  case directory_found {
    True -> walk_directory(directory, path, kind, checked_from_version)
    False -> Ok(find_documents_of_kind(path, kind, checked_from_version))
  }
}

fn find_documents_of_kind(
  path: String,
  kind: DocumentKind,
  checked_from_version: Version,
) -> List(#(String, DocumentKind)) {
  let in_scope = is_document_in_scope(kind, path, checked_from_version)
  case has_document_extension(path, kind, in_scope) {
    True -> [#(path, kind)]
    False -> []
  }
}

fn get_file_extension(kind: DocumentKind) -> String {
  case kind {
    MarkdownDocument | ReleaseNotes | Changelog -> ".md"
    GleamSource -> ".gleam"
  }
}

fn load_source_file(
  path: String,
  directory: String,
) -> Result(String, FileError) {
  read(join(directory, path))
}

fn is_checked_entry(name: String) -> Bool {
  !contains(skipped_directory_names, name)
}

fn walk_child(
  name: String,
  directory: String,
  path: String,
  kind: DocumentKind,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  walk_entry(directory, join(path, name), kind, checked_from_version)
}

fn validate_document(
  kind: DocumentKind,
  path: String,
  text: String,
  context: CheckContext,
) -> Report {
  case kind {
    MarkdownDocument -> validate_markdown_file(path, text, context)
    ReleaseNotes -> validate_release_notes(path, text, context)
    Changelog -> validate_changelog(path, text, context)
    GleamSource -> validate_gleam_source(path, text, context)
  }
}

fn find_configured_files(
  is_file: Bool,
  root: CheckedRoot,
  checked_from_version: Version,
) -> Result(List(#(String, DocumentKind)), CheckError) {
  case is_file, root.presence {
    True, _ -> Ok(find_root_documents(root, checked_from_version))
    False, MayBeMissing -> Ok([])
    False, MustExist -> Error(MissingRoot(root.path))
  }
}

fn is_root_in_scope(root: CheckedRoot, checked_from_version: Version) -> Bool {
  case root.kind {
    ReleaseNotes ->
      result.is_error(parse_release_notes_version(root.path))
      || is_checked_release_notes(root.path, checked_from_version)
    MarkdownDocument | GleamSource | Changelog -> True
  }
}

fn is_document_in_scope(
  kind: DocumentKind,
  path: String,
  checked_from_version: Version,
) -> Bool {
  case kind {
    ReleaseNotes -> is_checked_release_notes(path, checked_from_version)
    MarkdownDocument | GleamSource | Changelog -> True
  }
}

fn has_document_extension(
  path: String,
  kind: DocumentKind,
  in_scope: Bool,
) -> Bool {
  ends_with(path, get_file_extension(kind)) && in_scope
}
