///|
test "text length validates stored text and refuses ambiguous Unicode counts" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let rule = @xlsx.DataValidation::new(false)
  rule.set_sqref("A2")
  rule.set_range(IntValue(2), IntValue(3), TextLength, Between)
  sheet.add_data_validation(rule)
  let template = compile_template(@xlsx.write(book)[:], "Quote")
  for accepted in ["AB", "中 文", "e\u0301", "A😀"] {
    sheet.set_cell("A2", accepted)
    guard inspect_submission(template, @xlsx.write(book)[:]) is Accepted(cells) &&
      cells[0].value is Text(actual) else {
      fail("Expected accepted text")
    }
    assert_eq(actual, accepted)
  }
  for
    (text, expected) in [
      ("A", "invalid_value"),
      ("四个汉字", "invalid_value"),
      ("😀", "ambiguous_text_length"),
      ("AB😀", "ambiguous_text_length"),
      ("", "required"),
    ] {
    sheet.set_cell("A2", text)
    let findings = validate_submission(template, @xlsx.write(book)[:])
    assert_eq(findings.map(f => (f.cell, f.code)), [("A2", expected)])
  }
  sheet.set_cell_value("A2", Numeric(12.0))
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:])[0].code,
    "invalid_value",
  )
}

///|
fn optional_text_length(operand : String) -> Bytes raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let rule = @xlsx.DataValidation::new(true)
  rule.set_sqref("A2")
  rule.set_range(TextValue(operand), TextValue(""), TextLength, LessThanOrEqual)
  sheet.add_data_validation(rule)
  @xlsx.write(book)
}

///|
test "text length rejects invalid operands and preserves the optional blank policy" {
  for operand in ["-1", "1.5", "LEN(B2)"] {
    let bytes = optional_text_length(operand)
    let rejected = try {
      ignore(compile_template(bytes[:], "Quote"))
      false
    } catch {
      InvalidTemplate(message) => message.contains("A2")
      _ => false
    }
    assert_true(rejected, msg=operand)
  }
  let bytes = optional_text_length("3")
  let template = compile_template(bytes[:], "Quote")
  assert_true(validate_submission(template, bytes[:]).is_empty())
}
