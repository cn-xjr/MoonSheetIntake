///|
test "unused governed rows are omitted while partially filled rows are still required" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "EUR")
  sheet.set_cell("A3", "")
  sheet.set_cell("E3", "outside the validation area")
  let bytes = @xlsx.write(book)
  assert_eq(validate_submission(template, bytes[:]).map(f => f.cell), ["A3"])
  guard inspect_submission(template, bytes[:], skip_empty_rows=true)
    is Accepted(cells) else {
    fail("Expected row 3 to be ignored")
  }
  assert_eq(cells.map(cell => cell.cell), ["A2", "B2"])
  sheet.set_cell_value("B3", Numeric(1.0))
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:], skip_empty_rows=true).map(f => {
        (f.cell, f.code)
      },
    ),
    [("A3", "required")],
  )
}

///|
test "row skipping rejects all-empty submissions and detects formula-only rows" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:], skip_empty_rows=true).map(f => {
        f.code
      },
    ),
    ["empty_submission"],
  )
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "EUR")
  sheet.set_cell_formula("B3", "\"\"")
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:], skip_empty_rows=true).map(f => {
        (f.cell, f.code)
      },
    ),
    [("A3", "required"), ("B3", "formula_not_supported")],
  )
}
