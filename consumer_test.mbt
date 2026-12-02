///|
test "a consumer can reuse a compiled policy for reporting and typed imports" {
  let workbook = @xlsx.Workbook::new()
  let sheet = workbook.add_sheet("Registration")
  sheet.set_cell("A1", "Session")
  sheet.add_data_validation_list(
    "A2",
    ["Morning", "Afternoon"],
    allow_blank=false,
  )
  let policy = @moonsheetintake.compile_template(
    @xlsx.write(workbook)[:],
    "Registration",
    header_row=1,
  )
  assert_eq(@moonsheetintake.describe_template(policy).covered_cells, 1)

  sheet.set_cell("A2", "Evening")
  let rejected = @xlsx.write(workbook)
  guard @moonsheetintake.inspect_rows(policy, rejected[:])
    is RejectedRows(findings) else {
    fail("Expected the unapproved session to be rejected")
  }
  assert_eq(findings.map(item => (item.cell, item.code)), [
    ("A2", "invalid_value"),
  ])

  sheet.set_cell("A2", "Morning")
  let approved = @xlsx.write(workbook)
  guard @moonsheetintake.inspect_rows(policy, approved[:]) is AcceptedRows(rows) else {
    fail("Expected the corrected registration to be accepted")
  }
  assert_eq(rows.map(record => record.row), [2])
  assert_true(rows[0].fields.get("Session") is Some(Text("Morning")))
}
