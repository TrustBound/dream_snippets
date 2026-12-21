//// Doc comment: check.summary
////
//// Writes the last line of the output.

import dream_snippets/check.{
  Problem, Report, UnlabelledFence, empty_report, summary,
}

pub fn summary_line() -> String {
  let report =
    Report(
      ..empty_report(),
      blocks_checked: 12,
      diff_blocks_checked: 2,
      command_blocks_checked: 1,
      output_blocks_checked: 4,
      problems: [Problem("README.md", 3, UnlabelledFence)],
    )
  // Returns "12 blocks and 2 diff blocks checked in 9 files, 1 problem; 0 file blocks, 1 command block and 4 output blocks checked; 0 illustration blocks"
  summary(report, 9)
}
