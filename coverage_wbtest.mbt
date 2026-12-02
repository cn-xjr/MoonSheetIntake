///|
test "coverage preflight detects values and formulas below bound headers outside rule areas" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "EUR")
  sheet.set_cell("A3", "USD")
  sheet.set_cell("C4", "notes outside bound columns")
  sheet.set_cell("B5", "")
  sheet.set_cell_value("B10", Numeric(2.0))
  sheet.set_cell_formula("A4", "\"\"")
  let bytes = @xlsx.write(book)
  assert_true(validate_submission(template, bytes[:]).is_empty())
  guard inspect_rows(
      template,
      bytes[:],
      skip_empty_rows=true,
      reject_uncovered=true,
    )
    is RejectedRows(findings) else {
    fail("Expected entries outside rule coverage")
  }
  assert_eq(findings.map(f => (f.cell, f.code)), [
    ("A4", "input_outside_coverage"),
    ("B10", "input_outside_coverage"),
  ])
  sheet.set_cell("A4", "")
  sheet.set_cell("B10", "")
  assert_true(
    inspect_rows(template, @xlsx.write(book)[:], reject_uncovered=true)
    is AcceptedRows(_),
  )
}
