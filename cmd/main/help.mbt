///|
fn command_usage(mode : String) -> String {
  match mode {
    "verify" =>
      (
        #|Usage: sheetintake verify [options] TEMPLATE.xlsx SHEET SUBMISSION.xlsx ...
        #|       sheetintake verify [options] --submission-dir DIR TEMPLATE.xlsx SHEET
        #|       sheetintake verify --policy POLICY.json [options] TEMPLATE.xlsx SUBMISSION.xlsx ...
        #|
        #|  --header-row N          Bind the approved column headers.
        #|  --include-values        Include accepted cells by A1 address.
        #|  --include-rows          Include accepted rows by header. Requires --header-row.
        #|  --skip-empty-rows       Skip wholly empty governed rows.
        #|  --unique-by HEADER      Require a unique key. Repeat for a composite key.
        #|  --reject-uncovered      Reject input beyond rule coverage in bound columns.
        #|  --submission-dir DIR    Read XLSX submissions from one directory.
        #|  --atomic                Check keys across files with --policy, optionally --include-rows.
        #|  --policy POLICY.json    Use configured sheet names and validation options.
        #|
        #|One JSON line per submission or one report with --atomic. Exit 0 on success, 1 on rejection, 2 on error.
      )
    "describe" =>
      (
        #|Usage: sheetintake describe [--header-row N] TEMPLATE.xlsx SHEET
        #|       sheetintake describe --policy POLICY.json TEMPLATE.xlsx
        #|Write the effective policy as JSON. Exit 0 on success, 2 on error.
      )
    "compare" =>
      (
        #|Usage: sheetintake compare [--header-row N] BASE.xlsx CANDIDATE.xlsx SHEET
        #|       sheetintake compare --policy OLD.json BASE.xlsx NEW.json CANDIDATE.xlsx
        #|Write the policy changes as JSON. Exit 0 if identical, 1 if changed, 2 on error.
      )
    _ =>
      (
        #|Usage: sheetintake <verify|describe|compare> [options]
        #|  verify    Check returned workbooks against an approved template.
        #|  describe  Show the effective policy in an approved template.
        #|  compare   Compare the effective policies of two templates.
        #|
        #|Run sheetintake <command> --help for options and exit statuses.
      )
  }
}
