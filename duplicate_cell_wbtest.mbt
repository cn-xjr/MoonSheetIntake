///|
fn repeated_cell_book(first : Double, second : Double) -> Bytes raise {
  let book = order_book()
  let sheet = book.sheet("Orders").unwrap()
  sheet.set_cell_value("B2", Numeric(first))
  let other = order_book().sheet("Orders").unwrap()
  other.set_cell_value("B2", Numeric(second))
  let original = other.cells
    .iter()
    .find_first(c => c.reference == "B2")
    .unwrap()
  sheet.cells.push(original)
  @xlsx.write(book)
}

///|
test "duplicate coordinates are rejected before lookup in either order" {
  let book = order_book()
  let policy = configured(book, order_config(""))
  for (first, second) in [(0.0, 2147483648.0), (2147483648.0, 0.0), (1.0, 1.0)] {
    let bytes = repeated_cell_book(first, second)
    let parsed = @xlsx.read(bytes[:])
    assert_eq(
      parsed.sheet("Orders").unwrap().cells
      .filter(c => c.reference == "B2")
      .length(),
      2,
    )
    for template in [true, false] {
      try {
        if template {
          ignore(compile_template(bytes[:], "Orders"))
        } else {
          ignore(inspect_workbook(policy, bytes[:]))
        }
        fail("Expected ambiguous workbook to fail")
      } catch {
        InvalidTemplate(msg) =>
          assert_true(msg.contains("Duplicate cell Orders!B2"), msg~)
        err => raise err
      }
    }
  }
  assert_true(
    inspect_workbook(policy, @xlsx.write(book)[:]) is WorkbookAccepted([]),
  )
}

///|
test "duplicate detection is sheet local and blocks the complete batch" {
  let book = order_book()
  book.add_sheet("Inventory").set_cell("B2", "other")
  let p = configured(book, order_config(""))
  let files : Array[BatchInput] = [
    WorkbookFile("good", @xlsx.write(book)),
    WorkbookFile("ambiguous", repeated_cell_book(0, 1)),
  ]
  let report = inspect_batch(p, files[:], include_rows=true)
  assert_eq((report.errors, report.blocked, report.accepted), (1, 1, 0))
  assert_true(report.files[1].error.unwrap().contains("Orders!B2"))
  assert_false(ToJson::to_json(report).stringify().contains("\"sheets\""))
}
