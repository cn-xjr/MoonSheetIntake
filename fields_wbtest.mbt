///|
fn order_book() -> @xlsx.Workbook raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Orders")
  for
    (cell, label) in [
      ("A1", "ID"),
      ("B1", "Qty"),
      ("C1", "Price"),
      ("D1", "Mode"),
      ("E1", "Note"),
    ] {
    sheet.set_cell(cell, label)
  }
  sheet.set_cell("A2", "001")
  sheet.set_cell_value("B2", Numeric(0))
  sheet.set_cell_value("C2", Numeric(2.5))
  sheet.set_cell("D2", "Pickup")
  book
}

///|
fn order_config(extra : String) -> String {
  let base =
    #|{"sheet":"Orders","header_row":1,"skip_empty_rows":true,"fields":[{"range":"A2:A4","type":"text","min":3,"max":4},{"range":"B2:B4","type":"whole","min":0},{"range":"C2:C4","type":"decimal","max":20.5},{"range":"D2:D4","type":"text","enum":["Pickup","Courier"]},{"range":"E2:E4","type":"text","allow_blank":true}]
  base + extra + "}"
}

///|
test "a workbook without native rules exports typed fields and optional blanks" {
  let book = order_book()
  let policy = configured(book, order_config(""))
  let bytes = @xlsx.write(book)
  guard inspect_workbook(policy, bytes[:], output=RowsBySheet)
    is WorkbookAccepted([SheetRows(_, [row])]) else {
    fail("Expected one order")
  }
  assert_true(row.fields.get("Qty") is Some(NumberValue(0)))
  assert_true(row.fields.get("Price") is Some(NumberValue(2.5)))
  assert_true(row.fields.get("ID") is Some(Text("001")))
  assert_true(row.fields.get("Note") is Some(Blank))
  assert_true(
    describe_workbook_policy(policy)
    .stringify()
    .contains("\"covered_cells\":15"),
  )
}

///|
test "overlay fields reject outliers, numeric text and incomplete rows" {
  let book = order_book()
  let policy = configured(book, order_config(""))
  let sheet = book.sheet("Orders").unwrap()
  sheet.set_cell("A2", "AB")
  sheet.set_cell("B2", "3")
  sheet.set_cell_value("C2", Numeric(20.51))
  sheet.set_cell("D2", "Air")
  sheet.set_cell("E4", " ")
  let failures = rejected_cells(policy, book)
  assert_eq(failures.length(), 8)
  assert_true(failures.contains(("Orders", "B2", "invalid_value")))
  assert_true(failures.contains(("Orders", "D4", "required")))
}

///|
test "external fields and native validations share one address space" {
  let book = approved_workbook()
  let spec =
    #|{"sheet":"Quote","fields":[{"range":"C2","type":"whole","min":-2147483648,"max":2147483647}]}
  let policy = configured(book, spec)
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "EUR")
  sheet.set_cell("A3", "USD")
  for n in [-2147483648.0, 2147483647.0] {
    sheet.set_cell_value("C2", Numeric(n))
    assert_true(
      inspect_workbook(policy, @xlsx.write(book)[:]) is WorkbookAccepted(_),
    )
  }
  config_error(book, spec.replace(old="C2", new="A2"), "Overlapping")
  config_error(book, spec.replace(old="C2", new="C1:C99997"), "budget")
  sheet.merge_cells("C2:D2")
  config_error(book, spec, "merged")
}

///|
test "unsupported or conflicting constraints cannot weaken a field" {
  let book = order_book()
  for
    (field, reason) in [
      ("\"type\":\"text\",\"min\":-1", "nonnegative"),
      ("\"type\":\"text\",\"enum\":[\"ok\"],\"min\":3", "length"),
      ("\"type\":\"text\",\"enum\":[\"x\",\"x\"]", "Duplicate"),
      ("\"type\":\"whole\",\"max\":2147483648", "integer"),
      ("\"type\":\"whole\",\"max\":1.00000000000000001", "integer"),
      ("\"type\":\"whole\",\"min\":2,\"max\":1", "reversed"),
      ("\"type\":\"decimal\",\"enum\":[\"x\"]", "text"),
      ("\"type\":\"decimal\",\"min\":1e400", "finite"),
      ("\"type\":\"text\",\"allow_blank\":null", "boolean"),
      ("\"type\":\"int\"", "type"),
      ("\"type\":\"text\",\"regex\":\".*\"", "regex"),
    ] {
    config_error(
      book,
      "{\"sheet\":\"Orders\",\"fields\":[{\"range\":\"A2\"," + field + "}]}",
      reason,
    )
  }
}
