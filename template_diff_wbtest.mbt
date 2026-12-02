///|
fn revision_fixture(candidate : Bool, changes : Bool) -> Template raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  sheet.set_cell("A1", "Currency")
  sheet.set_cell("B1", if changes { "Min Quantity" } else { "Quantity" })
  sheet.set_cell("C1", "SKU")
  sheet.set_cell("D1", "Reference")
  if candidate {
    sheet.add_data_validation_list(
      "A2",
      ["EUR", "USD", "EUR"],
      allow_blank=false,
    )
    sheet.add_data_validation_list("A3", ["USD", "EUR"], allow_blank=false)
  } else {
    sheet.add_data_validation_list("A2:A3", ["USD", "EUR"], allow_blank=false)
  }
  let quantity = @xlsx.DataValidation::new(changes)
  quantity.set_sqref("B2")
  quantity.set_range(
    IntValue(if changes { 2 } else { 1 }),
    IntValue(100),
    Whole,
    Between,
  )
  sheet.add_data_validation(quantity)
  sheet.add_data_validation_list(
    if changes {
      "D2"
    } else {
      "C2"
    },
    ["fixed"],
    allow_blank=false,
  )
  compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
}

///|
test "equivalent dropdown acceptance and rule area splitting produce no changes" {
  let before = revision_fixture(false, false)
  let after = revision_fixture(true, false)
  assert_true(compare_templates(before, after).changes.is_empty())
}

///|
test "a different resolved dropdown option changes the policy for every covered cell" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let catalog = book.add_sheet("Catalog")
  catalog.set_cell("A1", "USD")
  catalog.set_cell("A2", "EUR")
  sheet.add_data_validation_list("A2:A3", ["=Catalog!$A$1:$A$2"])
  let before = compile_template(@xlsx.write(book)[:], "Quote")
  catalog.set_cell("A2", "GBP")
  let after = compile_template(@xlsx.write(book)[:], "Quote")
  assert_eq(
    compare_templates(before, after).changes.map(c => (c.cell, c.code)),
    [("A2", "constraint_changed"), ("A3", "constraint_changed")],
  )
}

///|
test "policy diff reports coverage, threshold, blank policy and header changes deterministically" {
  let before = revision_fixture(false, false)
  let after = revision_fixture(true, true)
  let diff = compare_templates(before, after)
  assert_eq(diff.previous_sheet, "Quote")
  assert_eq(diff.candidate_sheet, "Quote")
  let actual = diff.changes.map(change => change.cell + ":" + change.code)
  actual.sort()
  let expected = [
    "B1:header_changed", "B2:constraint_changed", "B2:blank_policy_changed", "C1:header_removed",
    "C2:rule_removed", "D1:header_added", "D2:rule_added",
  ]
  expected.sort()
  assert_eq(actual, expected)
  assert_eq(
    ToJson::to_json(diff),
    ToJson::to_json(compare_templates(before, after)),
  )
  let reversed = compare_templates(after, before)
  assert_true(
    reversed.changes.any(c => c.cell == "C2" && c.code == "rule_added"),
  )
}
