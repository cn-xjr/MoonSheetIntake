///|
fn configured(book : @xlsx.Workbook, sheets : String) -> WorkbookPolicy raise {
  let text = "{\"version\":1,\"sheets\":[" + sheets + "]}"
  compile_policy(@xlsx.write(book)[:], text[:])
}

///|
fn config_error(
  book : @xlsx.Workbook,
  sheets : String,
  part : String,
) -> Unit raise {
  try {
    ignore(configured(book, sheets))
    fail("Expected policy rejection for " + part)
  } catch {
    InvalidTemplate(message) => assert_true(message.contains(part), msg=message)
    error => raise error
  }
}

///|
fn rejected_cells(
  policy : WorkbookPolicy,
  book : @xlsx.Workbook,
) -> Array[(String, String, String)] raise {
  let bytes = @xlsx.write(book)
  guard inspect_workbook(policy, bytes[:], output=CellsBySheet)
    is WorkbookRejected(findings) else {
    fail("Expected workbook rejection")
  }
  assert_true(inspect_workbook(policy, bytes[:]) is WorkbookRejected(_))
  findings.map(f => (f.sheet, f.cell, f.code))
}

///|
test "fixed identifiers retain type and address, including inactive rows" {
  let book = approved_workbook()
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "USD")
  sheet.set_cell("C2", "001")
  sheet.set_cell("C3", "002")
  sheet.set_cell_value("D2", Bool(false))
  sheet.set_cell_value("D3", Numeric(0.0))
  let policy = configured(
    book,
    (
      #|{"sheet":"Quote","header_row":1,"skip_empty_rows":true,"fixed":["C2:D3","E2"]}
    ),
  )
  let clean = @xlsx.write(book)
  guard inspect_workbook(policy, clean[:], output=RowsBySheet)
    is WorkbookAccepted([SheetRows(_, [row])]) else {
    fail("One active row expected")
  }
  assert_eq(row.fields.length(), 2)
  assert_false(describe_workbook_policy(policy).stringify().contains("001"))
  sheet.set_cell("C2", "002")
  sheet.set_cell("C3", "001")
  sheet.set_cell_value("D2", Numeric(0.0))
  sheet.set_cell("D3", "0")
  sheet.set_cell("E2", "added")
  assert_eq(rejected_cells(policy, book).map(e => e.1), [
    "C2", "C3", "D2", "D3", "E2",
  ])
  assert_true(inspect_workbook(policy, clean[:]) is WorkbookAccepted(_))
}

///|
test "fixed only sheet blocks cached formulas and merged returns" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Version")
  sheet.set_cell("A1", "rev1")
  let policy = configured(book, "{\"sheet\":\"Version\",\"fixed\":[\"A1\"]}")
  sheet.set_cell_formula("A1", "\"rev1\"", value="rev1")
  assert_eq(rejected_cells(policy, book), [("Version", "A1", "fixed_mismatch")])
  config_error(book, "{\"sheet\":\"Version\",\"fixed\":[\"A1\"]}", "literal")
  sheet.merge_cells("A1:B1")
  assert_eq(rejected_cells(policy, book)[0].2, "merged_cell")
  config_error(book, "{\"sheet\":\"Version\",\"fixed\":[\"A1\"]}", "merged")
}

///|
test "reject overlapping and oversized fixed ranges before expansion" {
  let book = approved_workbook()
  for
    (ranges, reason) in [
      ("[\"C2:C3\",\"C3\"]", "Repeated"),
      ("[\"A1:XFD1048576\"]", "budget"),
      ("[\"A1:A99997\"]", "budget"),
      ("[\"C0\"]", "A1"),
      ("[]", "nonempty"),
    ] {
    config_error(book, "{\"sheet\":\"Quote\",\"fixed\":" + ranges + "}", reason)
  }
}
