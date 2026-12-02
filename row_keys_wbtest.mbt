///|
test "duplicate keys only report later matching rows in worksheet order" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  sheet.set_cell("A1", "SKU")
  let sku = @xlsx.DataValidation::new(true)
  sku.set_sqref("A2:A3")
  sku.set_sqref("A10")
  sku.set_range(IntValue(1), IntValue(10), TextLength, Between)
  sheet.add_data_validation(sku)
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  sheet.set_cell("A2", "SKU-01")
  sheet.set_cell("A10", "SKU-01")
  let bytes = @xlsx.write(book)
  assert_true(inspect_submission(template, bytes[:]) is Accepted(_))
  guard inspect_submission(
      template,
      bytes[:],
      skip_empty_rows=true,
      unique_by="SKU",
    )
    is Rejected(findings) else {
    fail("Expected a duplicate")
  }
  assert_eq(findings.map(f => (f.cell, f.code, f.expected)), [
    ("A10", "duplicate_row_key", "a unique key; first occurrence at A2"),
  ])
  sheet.set_cell("A10", "sku-01")
  assert_true(
    inspect_submission(
      template,
      @xlsx.write(book)[:],
      skip_empty_rows=true,
      unique_by="SKU",
    )
    is Accepted(_),
  )
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:], unique_by="SKU").map(f => {
      (f.cell, f.code)
    }),
    [("A3", "row_key_required")],
  )
}

///|
test "uniqueness requires a bound header and governed key cells on every row" {
  let book = approved_workbook()
  book.sheet("Quote").unwrap().add_data_validation_list("B4", ["extra"])
  let bytes = @xlsx.write(book)
  let template = compile_template(bytes[:], "Quote", header_row=1)
  for (label, diagnostic) in [("SKU", "bound header"), ("Currency", "row 4")] {
    let rejected = try {
      ignore(validate_submission(template, bytes[:], unique_by=label))
      false
    } catch {
      InvalidTemplate(message) => message.contains(diagnostic)
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "composite keys require a complete combination and retain component boundaries" {
  let book = approved_workbook()
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A2", "EUR")
  sheet.set_cell("A3", "EUR")
  sheet.set_cell_value("B2", Numeric(1.0))
  sheet.set_cell_value("B3", Numeric(2.0))
  let bytes = @xlsx.write(book)
  let template = compile_template(bytes[:], "Quote", header_row=1)
  let columns = ["Currency", "Quantity"]
  assert_true(
    validate_submission(template, bytes[:], unique_by_columns=columns[:]).is_empty(),
  )
  sheet.set_cell_value("B3", Numeric(1.0))
  assert_eq(
    validate_submission(
      template,
      @xlsx.write(book)[:],
      unique_by_columns=columns[:],
    ).map(f => (f.cell, f.code)),
    [("A3", "duplicate_row_key")],
  )
  let returned = @xlsx.Workbook::new()
  let incomplete = returned.add_sheet("Quote")
  incomplete.set_cell("A1", "Currency")
  incomplete.set_cell("B1", "Quantity")
  incomplete.set_cell("A2", "EUR")
  incomplete.set_cell("A3", "EUR")
  assert_eq(
    validate_submission(
      template,
      @xlsx.write(returned)[:],
      unique_by_columns=columns[:],
    ).map(f => f.code),
    ["row_key_required", "row_key_required"],
  )
  let repeated = ["Currency", "Currency"]
  let rejected = try {
    ignore(
      validate_submission(template, bytes[:], unique_by_columns=repeated[:]),
    )
    false
  } catch {
    InvalidTemplate(message) => message.contains("Repeated unique key header")
    _ => false
  }
  assert_true(rejected)
}
