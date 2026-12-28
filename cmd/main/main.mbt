///|
#cfg(target="native")
extern "C" fn exit_process(code : Int32) -> Unit = "exit"

///|
#cfg(target="wasm")
#unsafe_skip_stub_check
fn exit_process(code : Int32) -> Unit = "moonbitlang/async" "runtime/exit"

///|
async fn read_workbook(path : String) -> Bytes {
  read_bounded_file(
    path,
    @intake.MAX_WORKBOOK_BYTES,
    "Expected a regular XLSX file of up to 16 MB",
  )
}

///|
async fn read_bounded_file(
  path : String,
  size_limit : Int32,
  message : String,
) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  guard file.kind() is Regular && file.size() <= size_limit.to_int64() else {
    fail(message)
  }
  let buffer = Buffer()
  while file.read_some(max_len=65_536) is Some(chunk) {
    if buffer.length() + chunk.length() > size_limit {
      fail(message)
    }
    buffer.write_bytesview(chunk)
  }
  buffer.to_bytes()
}

///|
fn intake_error_text(error : Error) -> String {
  match error {
    @intake.WorkbookLimitExceeded(kind~, limit~, actual~) =>
      "XLSX workbook exceeds the " +
      kind +
      " limit (" +
      actual.to_string() +
      " > " +
      limit.to_string() +
      ")"
    @intake.InvalidTemplate(message) => message
    @intake.UnsupportedWorkbookSelection =>
      "Unsupported worksheet selection. Select one cell on the affected worksheet, save a copy as XLSX, and retry."
    _ => error.to_string()
  }
}

///|
async fn read_template(
  path : String,
  sheet : String,
  header_row : Int32?,
) -> @intake.Template {
  @intake.compile_template(read_workbook(path)[:], sheet, header_row?) catch {
    error =>
      fail(
        "Template " +
        Json::string(path).stringify() +
        ": " +
        intake_error_text(error),
      )
  }
}

///|
priv enum ExportFormat {
  Diagnostics
  Cells
  Rows
}

///|
async fn run() -> Int32 {
  let args = @env.args()
  if args.length() == 2 && (args[1] == "--help" || args[1] == "-h") {
    @stdio.stdout.write(command_usage("") + "\n")
    return 0
  }
  guard args.get(1) is Some(mode) &&
    (mode == "describe" || mode == "verify" || mode == "compare") else {
    fail(command_usage(""))
  }
  let usage = command_usage(mode)
  if args.length() == 3 && (args[2] == "--help" || args[2] == "-h") {
    @stdio.stdout.write(usage + "\n")
    return 0
  }
  let mut offset = 2
  let mut header_row = None
  let mut export_format = Diagnostics
  let mut skip_empty_rows = false
  let unique_by_columns : Array[String] = []
  let mut submission_dir = None
  let mut reject_uncovered = false
  let mut atomic_batch = false
  let mut policy_path = None
  while args.get(offset) is Some(option) && option.has_prefix("--") {
    match option {
      "--header-row" => {
        guard header_row is None && args.get(offset + 1) is Some(row) else {
          fail("Supply --header-row N once")
        }
        header_row = Some(
          @string.parse_int(row) catch {
            _ => fail("--header-row must be an integer")
          },
        )
        offset += 2
      }
      "--include-values" | "--include-rows" => {
        guard mode == "verify" && export_format is Diagnostics else {
          fail(
            "Choose one of --include-values and --include-rows in verify mode",
          )
        }
        export_format = if option == "--include-rows" { Rows } else { Cells }
        offset += 1
      }
      "--skip-empty-rows" => {
        guard mode == "verify" && !skip_empty_rows else {
          fail("Supply --skip-empty-rows once in verify mode")
        }
        skip_empty_rows = true
        offset += 1
      }
      "--unique-by" => {
        guard mode == "verify" && args.get(offset + 1) is Some(label) else {
          fail("Supply --unique-by HEADER in verify mode")
        }
        unique_by_columns.push(label)
        offset += 2
      }
      "--submission-dir" => {
        guard mode == "verify" &&
          submission_dir is None &&
          args.get(offset + 1) is Some(directory) else {
          fail("Supply --submission-dir DIR once in verify mode")
        }
        submission_dir = Some(directory)
        offset += 2
      }
      "--atomic" => {
        guard !atomic_batch && mode == "verify" else {
          fail("Supply --atomic once in verify mode")
        }
        atomic_batch = true
        offset += 1
      }
      "--policy" => {
        guard policy_path is None && args.get(offset + 1) is Some(path) else {
          fail("Supply --policy POLICY.json once")
        }
        policy_path = Some(path)
        offset += 2
      }
      "--reject-uncovered" => {
        guard mode == "verify" && !reject_uncovered else {
          fail("Supply --reject-uncovered once in verify mode")
        }
        reject_uncovered = true
        offset += 1
      }
      "--" => {
        offset += 1
        break
      }
      _ => fail("Unknown option " + option + "\n" + usage)
    }
  }
  if atomic_batch && (policy_path is None || export_format is Cells) {
    fail(
      "--atomic requires --policy and supports diagnostics or --include-rows",
    )
  }
  if policy_path is Some(_) &&
    (
      header_row is Some(_) ||
      skip_empty_rows ||
      reject_uncovered ||
      !unique_by_columns.is_empty()
    ) {
    fail(
      "--policy supplies header and validation options; remove the corresponding flags",
    )
  }
  if policy_path is None && export_format is Rows && header_row is None {
    fail("--include-rows requires --header-row N")
  }
  if reject_uncovered && header_row is None {
    fail("--reject-uncovered requires --header-row N")
  }
  let remaining = args.length() - offset
  if mode == "compare" {
    guard remaining == 3 else { fail(usage) }
    if policy_path is Some(base) {
      let previous = read_policy(base, args[offset], false)
      let candidate = read_policy(args[offset + 1], args[offset + 2], false)
      let changes = @intake.compare_workbook_policies(previous, candidate)
      @stdio.stdout.write(
        Json::object({ "changes": ToJson::to_json(changes) }).stringify() + "\n",
      )
      return if changes.is_empty() { 0 } else { 1 }
    }
    let sheet = args[offset + 2]
    let previous = read_template(args[offset], sheet, header_row)
    let candidate = read_template(args[offset + 1], sheet, header_row)
    let comparison = @intake.compare_templates(previous, candidate)
    @stdio.stdout.write(ToJson::to_json(comparison).stringify() + "\n")
    return if comparison.changes.is_empty() { 0 } else { 1 }
  }
  let operands = if policy_path is Some(_) { 1 } else { 2 }
  guard (mode == "describe" && remaining == operands) ||
    (
      mode == "verify" &&
      (if submission_dir is Some(_) {
        remaining == operands
      } else {
        remaining > operands
      })
    ) else {
    fail(usage)
  }
  let compiled_policy = match policy_path {
    Some(path) => Some(read_policy(path, args[offset], export_format is Rows))
    None => None
  }
  let template = if compiled_policy is None {
    Some(read_template(args[offset], args[offset + 1], header_row))
  } else {
    None
  }
  if mode == "describe" {
    let summary = match compiled_policy {
      Some(policy) => @intake.describe_workbook_policy(policy)
      None => ToJson::to_json(@intake.describe_template(template.unwrap()))
    }
    @stdio.stdout.write(summary.stringify() + "\n")
    return 0
  }
  let (paths, template_realpath) = match submission_dir {
    Some(directory) => {
      let files = @fs.readdir(directory, include_hidden=false, sort=true)
        .filter(name => {
          !name.has_prefix("~$") && name.to_lower().has_suffix(".xlsx")
        })
        .map(name => directory + "/" + name)
      (files, Some(@fs.realpath(args[offset])))
    }
    None => (args[offset + operands:].to_owned(), None)
  }
  if atomic_batch {
    return run_batch(
      compiled_policy.unwrap(),
      paths,
      template_realpath,
      export_format is Rows,
    )
  }
  let mut exit_code = 0
  let mut reported = false
  for path in paths {
    let report = try {
      if template_realpath is Some(approved_path) {
        guard @fs.kind(path, follow_symlink=false) is Regular else {
          fail("Expected a regular XLSX file in the submissions directory")
        }
        if @fs.realpath(path) == approved_path {
          continue
        }
      }
      let bytes = read_workbook(path)
      let (findings, accepted) = if compiled_policy is Some(policy) {
        inspect_with_policy(policy, bytes[:], export_format)
      } else {
        let template = template.unwrap()
        match export_format {
          Rows =>
            match
              @intake.inspect_rows(
                template,
                bytes[:],
                skip_empty_rows~,
                unique_by_columns=unique_by_columns[:],
                reject_uncovered~,
              ) {
              AcceptedRows(rows) =>
                (
                  [],
                  Some(
                    ("rows", Json::array(rows.map(row => ToJson::to_json(row)))),
                  ),
                )
              RejectedRows(findings) => (findings, None)
            }
          Cells =>
            match
              @intake.inspect_submission(
                template,
                bytes[:],
                skip_empty_rows~,
                unique_by_columns=unique_by_columns[:],
                reject_uncovered~,
              ) {
              Accepted(cells) =>
                (
                  [],
                  Some(
                    (
                      "values",
                      Json::array(cells.map(cell => ToJson::to_json(cell))),
                    ),
                  ),
                )
              Rejected(findings) => (findings, None)
            }
          Diagnostics =>
            (
              @intake.validate_submission(
                template,
                bytes[:],
                skip_empty_rows~,
                unique_by_columns=unique_by_columns[:],
                reject_uncovered~,
              ),
              None,
            )
        }
      }
      if !findings.is_empty() {
        exit_code = exit_code.max(1)
      }
      let fields : Map[String, Json] = {
        "file": Json::string(path),
        "findings": Json::array(findings.map(item => ToJson::to_json(item))),
      }
      if accepted is Some((name, value)) {
        fields[name] = value
      }
      Json::object(fields)
    } catch {
      error => {
        exit_code = 2
        Json::object({
          "file": Json::string(path),
          "error": Json::string(intake_error_text(error)),
        })
      }
    }
    @stdio.stdout.write(report.stringify() + "\n")
    reported = true
  }
  guard reported else { fail("No XLSX submissions found in the directory") }
  exit_code
}

///|
async fn main {
  let code = run() catch {
    error => {
      @stdio.stderr.write(intake_error_text(error) + "\n")
      2
    }
  }
  exit_process(code)
}
