///|
async fn read_policy(
  path : String,
  template : String,
  include_rows : Bool,
) -> @intake.WorkbookPolicy {
  let bytes = read_bounded_file(
    path, 65_536, "Expected a regular JSON policy file of up to 64 KiB",
  )
  @intake.compile_policy(
    read_workbook(template)[:],
    @utf8.decode(bytes[:], ignore_bom=true)[:],
    require_rows=include_rows,
  ) catch {
    error =>
      fail(
        "Policy " +
        Json::string(path).stringify() +
        ": " +
        intake_error_text(error),
      )
  }
}

///|
fn inspect_with_policy(
  policy : @intake.WorkbookPolicy,
  bytes : BytesView,
  format : ExportFormat,
) -> (Array[@intake.Finding], (String, Json)?) raise {
  let output = match format {
    Diagnostics => @intake.DiagnosticsOnly
    Cells => @intake.CellsBySheet
    Rows => @intake.RowsBySheet
  }
  match @intake.inspect_workbook(policy, bytes, output~) {
    WorkbookRejected(issues) => (issues, None)
    WorkbookAccepted(_) if format is Diagnostics => ([], None)
    WorkbookAccepted(sheets) => {
      let payload = sheets.map(sheet => {
        match sheet {
          SheetCells(name, cells) =>
            Json::object({
              "sheet": Json::string(name),
              "values": Json::array(cells.map(cell => ToJson::to_json(cell))),
            })
          SheetRows(name, rows) =>
            Json::object({
              "sheet": Json::string(name),
              "rows": Json::array(rows.map(row => ToJson::to_json(row))),
            })
        }
      })
      ([], Some(("sheets", Json::array(payload))))
    }
  }
}

///|
async fn run_batch(
  policy : @intake.WorkbookPolicy,
  paths : Array[String],
  template : String?,
  include_rows : Bool,
) -> Int32 {
  let inputs : Array[@intake.BatchInput] = []
  let mut remaining = @intake.MAX_BATCH_BYTES
  for path in paths {
    let entry = try {
      if template is Some(approved) {
        guard @fs.kind(path, follow_symlink=false) is Regular else {
          fail("Expected a regular XLSX file in the submissions directory")
        }
        if @fs.realpath(path) == approved {
          continue
        }
      }
      let bytes = read_workbook(path)
      @intake.WorkbookFile(path, bytes)
    } catch {
      error => @intake.FileError(path, intake_error_text(error))
    }
    if entry is WorkbookFile(_, bytes) {
      remaining -= bytes.length()
      guard remaining >= 0 else { fail("Batch exceeds 32 MB of XLSX data") }
    }
    guard inputs.length() < @intake.MAX_BATCH_FILES else {
      fail("Batch exceeds 64 files")
    }
    inputs.push(entry)
  }
  let report = @intake.inspect_batch(policy, inputs[:], include_rows~)
  @stdio.stdout.write(ToJson::to_json(report).stringify() + "\n")
  if report.errors > 0 {
    2
  } else if report.rejected > 0 {
    1
  } else {
    0
  }
}
