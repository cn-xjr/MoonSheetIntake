///|
test "returned merges block import only when they touch governed cells" {
  let book = approved_workbook()
  let sheet = book.sheet("Quote").unwrap()
  sheet.merge_cells("E1:F2")
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  sheet.set_cell("A2", "USD")
  sheet.set_cell("A3", "EUR")
  assert_true(inspect_submission(template, @xlsx.write(book)[:]) is Accepted(_))
  sheet.merge_cells("B2:C2")
  sheet.merge_cells("B1:C1")
  let bytes = @xlsx.write(book)
  guard inspect_submission(template, bytes[:]) is Rejected(findings) else {
    fail("Expected a layout rejection")
  }
  assert_eq(findings.map(f => (f.cell, f.code, f.expected)), [
    ("B1", "merged_cell", "unmerged cells at B1:C1"),
    ("B2", "merged_cell", "unmerged cells at B2:C2"),
  ])
  sheet.unmerge_cells("B1:C1")
  sheet.unmerge_cells("B2:C2")
  assert_true(inspect_submission(template, @xlsx.write(book)[:]) is Accepted(_))
}

///|
test "approval rejects merged rule areas, bound headers and dropdown sources" {
  for
    (range, message) in [
      ("B3:C3", "Validation area"),
      ("B1:C1", "Header B1"),
      ("D1:E1", "Dropdown source"),
    ] {
    let book = approved_workbook()
    let sheet = book.sheet("Quote").unwrap()
    sheet.set_cell("D1", "EUR")
    sheet.add_data_validation_list("D4", ["=$D$1"])
    sheet.merge_cells(range)
    let rejected = try {
      ignore(compile_template(@xlsx.write(book)[:], "Quote", header_row=1))
      false
    } catch {
      InvalidTemplate(error) => error.contains(message) && error.contains(range)
      _ => false
    }
    assert_true(rejected, msg=range)
  }
}
