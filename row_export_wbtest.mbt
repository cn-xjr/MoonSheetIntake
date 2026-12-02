///|
test "named row export keeps original order and distinguishes absent fields from blank values" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  sheet.set_cell("A1", "Currency")
  sheet.set_cell("B1", "Quantity")
  let currency = @xlsx.DataValidation::new(false)
  currency.set_sqref("A2:A3")
  currency.set_sqref("A10")
  currency.set_drop_list(["USD", "EUR"])
  sheet.add_data_validation(currency)
  let quantity = @xlsx.DataValidation::new(true)
  quantity.set_sqref("B2")
  quantity.set_range(IntValue(1), IntValue(100), Whole, Between)
  sheet.add_data_validation(quantity)
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  sheet.set_cell("A2", "USD")
  sheet.set_cell("A10", "EUR")
  sheet.set_cell("B10", "outside rule")
  let bytes = @xlsx.write(book)
  guard inspect_rows(
      template,
      bytes[:],
      skip_empty_rows=true,
      unique_by="Currency",
    )
    is AcceptedRows(rows) else {
    fail("Expected accepted rows")
  }
  assert_eq(rows.map(row => row.row), [2, 10])
  assert_true(rows[0].fields.get("Quantity") is Some(Blank))
  assert_true(rows[1].fields.get("Quantity") is None)
  json_inspect(Json::array(rows.map(row => ToJson::to_json(row))), content=[
    { "row": 2, "fields": { "Currency": "USD", "Quantity": Json::null() } },
    { "row": 10, "fields": { "Currency": "EUR" } },
  ])
  assert_true(inspect_rows(template, bytes[:]) is RejectedRows(_))
}

///|
test "named row export requires header binding before inspecting a workbook" {
  let bytes = @xlsx.write(approved_workbook())
  let template = compile_template(bytes[:], "Quote")
  let rejected = try {
    ignore(inspect_rows(template, bytes[:]))
    false
  } catch {
    InvalidTemplate(message) => message.contains("bound header row")
    _ => false
  }
  assert_true(rejected)
}
