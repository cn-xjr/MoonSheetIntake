///|
test "accepted output preserves governed types, blanks and address order" {
  let book = approved_workbook()
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("C1", "Confirmed")
  sheet.add_data_validation_list("C2:C3", ["yes"], allow_blank=true)
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  sheet.set_cell("A2", "USD")
  sheet.set_cell("A3", "EUR")
  sheet.set_cell_value("B2", Numeric(10.0))
  sheet.set_cell("C3", "")
  sheet.set_cell("D2", "internal note")
  let bytes = @xlsx.write(book)
  guard inspect_submission(template, bytes[:]) is Accepted(cells) else {
    fail("Expected accepted quote")
  }
  let encoded = Json::array(cells.map(cell => ToJson::to_json(cell)))
  json_inspect(encoded, content=[
    { "cell": "A2", "value": "USD" },
    { "cell": "A3", "value": "EUR" },
    { "cell": "B2", "value": 10 },
    { "cell": "B3", "value": Json::null() },
    { "cell": "C2", "value": Json::null() },
    { "cell": "C3", "value": "" },
  ])
  guard inspect_submission(template, bytes[:]) is Accepted(repeated) else {
    fail("Expected deterministic acceptance")
  }
  assert_eq(encoded, Json::array(repeated.map(cell => ToJson::to_json(cell))))
}

///|
test "rejected output exposes only findings and can be retried after correction" {
  let book = approved_workbook()
  let sheet = book.sheet("Quote").unwrap()
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  sheet.set_cell("A2", "USD")
  sheet.set_cell_formula("A3", "\"EUR\"", value="EUR")
  let bytes = @xlsx.write(book)
  guard inspect_submission(template, bytes[:]) is Rejected(findings) else {
    fail("Expected rejection for formula")
  }
  assert_eq(
    findings.map(finding => ToJson::to_json(finding)),
    validate_submission(template, bytes[:]).map(finding => {
      ToJson::to_json(finding)
    }),
  )
  assert_eq(findings.map(finding => finding.code), ["formula_not_supported"])
  sheet.set_cell("A3", "EUR")
  assert_true(inspect_submission(template, @xlsx.write(book)[:]) is Accepted(_))
}
