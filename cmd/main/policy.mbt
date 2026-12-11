///|
async fn read_policy(
  path : String,
  template : String,
  include_rows : Bool,
) -> @intake.WorkbookPolicy {
  let bytes = read_bounded_file(
    path, 65_536, "Expected a regular JSON policy file of up to 64 KiB",
  )
  let sheets = @intake.parse_policy(@utf8.decode(bytes[:])[:])
  if include_rows {
    for sheet in sheets {
      guard sheet.header_row is Some(_) else {
        fail("Row export requires header_row for sheet " + sheet.sheet)
      }
    }
  }
  @intake.compile_workbook_policy(read_workbook(template)[:], sheets[:]) catch {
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
