///|
test "shared formula followers are rejected even where formula text is absent" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "USD")
  sheet.set_cell("A3", "EUR")
  sheet.set_cell_formula_opts(
    "B2",
    "10",
    opts=@xlsx.FormulaOpts::with_values(formula_type=Shared, range_ref="B2:B3"),
  )
  let bytes = @xlsx.write(book)
  let round_trip = @xlsx.read(bytes[:]).sheet("Quote").unwrap()
  assert_true(round_trip.get_cell_formula("B3") is None)
  guard inspect_submission(template, bytes[:]) is Rejected(findings) else {
    fail("Expected shared formula rejection")
  }
  assert_eq(findings.map(f => (f.cell, f.code)), [
    ("B2", "formula_not_supported"),
    ("B3", "formula_not_supported"),
  ])
}

///|
test "stored text inside an array formula output is excluded from export and dictionaries" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "USD")
  sheet.set_cell_formula_opts(
    "A3",
    "\"EUR\"",
    opts=@xlsx.FormulaOpts::with_values(formula_type=Array, range_ref="A3:C3"),
  )
  sheet.set_cell_value("B3", Numeric(10.0))
  sheet.set_cell("C3", "EUR")
  let bytes = @xlsx.write(book)
  let round_trip = @xlsx.read(bytes[:]).sheet("Quote").unwrap()
  assert_true(round_trip.get_cell_formula_info_rc(3, 2) is None)
  assert_eq(
    validate_submission(template, bytes[:]).map(f => (f.cell, f.code)),
    [("A3", "formula_not_supported"), ("B3", "formula_not_supported")],
  )
  sheet.add_data_validation_list("D4", ["=$C$3"])
  let rejected = try {
    ignore(compile_template(@xlsx.write(book)[:], "Quote"))
    false
  } catch {
    InvalidTemplate(message) => message.contains("Quote!C3")
    _ => false
  }
  assert_true(rejected)
}
