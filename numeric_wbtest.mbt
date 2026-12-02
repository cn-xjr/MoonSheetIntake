///|
test "numeric rule boundaries survive workbook round trips for all operators" {
  let cases : Array[(@xlsx.DataValidationOperator, String, Double, Double)] = [
    (Between, "5.5", 5.5, 5.75),
    (NotBetween, "5.5", 5.75, 5.5),
    (Equal, "", 2.5, 2.75),
    (NotEqual, "", 2.75, 2.5),
    (GreaterThan, "", 2.75, 2.5),
    (GreaterThanOrEqual, "", 2.5, 2.25),
    (LessThan, "", 2.25, 2.5),
    (LessThanOrEqual, "", 2.5, 2.75),
  ]
  for (op, second, good, bad) in cases {
    let workbook = @xlsx.Workbook::new()
    let page = workbook.add_sheet("Quote")
    let rule = @xlsx.DataValidation::new(false)
    rule.set_sqref("A1")
    rule.set_range(TextValue("2.5"), TextValue(second), Decimal, op)
    page.add_data_validation(rule)
    let template = compile_template(@xlsx.write(workbook)[:], "Quote")
    page.set_cell_value("A1", Numeric(good))
    assert_true(
      validate_submission(template, @xlsx.write(workbook)[:]).is_empty(),
    )
    page.set_cell_value("A1", Numeric(bad))
    assert_eq(
      validate_submission(template, @xlsx.write(workbook)[:])[0].code,
      "invalid_value",
    )
    page.set_cell("A1", "2.5")
    assert_eq(
      validate_submission(template, @xlsx.write(workbook)[:])[0].code,
      "invalid_value",
    )
  }
}

///|
test "whole comparisons enforce the signed 32-bit and integer domain" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let rule = @xlsx.DataValidation::new(false)
  rule.set_sqref("A1")
  rule.set_range(
    TextValue("-2147483648"),
    TextValue(""),
    Whole,
    GreaterThanOrEqual,
  )
  sheet.add_data_validation(rule)
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  for value in [-2147483648.0, 2147483647.0] {
    sheet.set_cell_value("A1", Numeric(value))
    assert_true(validate_submission(template, @xlsx.write(book)[:]).is_empty())
  }
  for value in [-2147483649.0, 2147483648.0, 2.25] {
    sheet.set_cell_value("A1", Numeric(value))
    assert_eq(
      validate_submission(template, @xlsx.write(book)[:])[0].code,
      "invalid_value",
    )
  }
}

///|
test "nonliteral, missing, or reversed numeric thresholds fail template compilation" {
  let cases : Array[(String, String, @xlsx.DataValidationOperator, String)] = [
    ("A1+1", "", Equal, "first operand"),
    ("1e500", "", Equal, "finite number"),
    ("1_000", "", Equal, "finite number"),
    ("10", "", Between, "second operand"),
    ("10", "2", NotBetween, "Reversed bounds"),
    ("10", "2", Equal, "Unexpected second"),
  ]
  for (first, second, op, expected) in cases {
    let book = @xlsx.Workbook::new()
    let sheet = book.add_sheet("Quote")
    let rule = @xlsx.DataValidation::new(false)
    rule.set_sqref("A1")
    rule.set_range(TextValue(first), TextValue(second), Decimal, op)
    sheet.add_data_validation(rule)
    let rejected = try {
      ignore(compile_template(@xlsx.write(book)[:], "Quote"))
      false
    } catch {
      InvalidTemplate(message) =>
        message.contains(expected) && message.contains("A1")
      _ => false
    }
    assert_true(rejected, msg=first)
  }
}
