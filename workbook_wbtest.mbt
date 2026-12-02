///|
test "workbook sheet budget applies to templates and submissions and allows the boundary" {
  let book = approved_workbook()
  for number in 2..<=64 {
    ignore(book.add_sheet("Sheet" + number.to_string()))
  }
  let boundary = @xlsx.write(book)
  let template = compile_template(boundary[:], "Quote")
  ignore(validate_submission(template, boundary[:]))
  ignore(book.add_sheet("Sheet65"))
  let excessive = @xlsx.write(book)
  for approve in [true, false] {
    let rejected = try {
      if approve {
        ignore(compile_template(excessive[:], "Quote"))
      } else {
        ignore(validate_submission(template, excessive[:]))
      }
      false
    } catch {
      WorkbookLimitExceeded(limit=64, actual=65, ..) => true
      _ => false
    }
    assert_true(rejected)
  }
  assert_eq(validate_submission(template, boundary[:]).map(f => f.code), [
    "required", "required",
  ])
}
