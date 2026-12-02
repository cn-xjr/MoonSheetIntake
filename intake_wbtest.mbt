///|
fn approved_workbook() -> @xlsx.Workbook raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  sheet.set_cell("A1", "Currency")
  sheet.set_cell("B1", "Quantity")
  sheet.add_data_validation_list("A2:A3", ["USD", "EUR"], allow_blank=false)
  let range = @xlsx.DataValidation::new(true)
  range.set_sqref("B2:B3")
  range.set_range(IntValue(1), IntValue(100), Whole, Between)
  sheet.add_data_validation(range)
  book
}

///|
test "column binding rejects swapped or formula-based headers before data checks" {
  let book = approved_workbook()
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  let sheet = book.sheet("Quote").unwrap()
  sheet.set_cell("A1", "Quantity")
  sheet.set_cell("B1", "Currency")
  let mismatches = validate_submission(template, @xlsx.write(book)[:])
  assert_eq(mismatches.map(f => (f.cell, f.code)), [
    ("A1", "header_mismatch"),
    ("B1", "header_mismatch"),
  ])
  sheet.set_cell_formula("A1", "\"Currency\"", value="Currency")
  sheet.set_cell("B1", "Quantity")
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:]).map(f => f.code),
    ["header_mismatch"],
  )
  let intersects = try {
    ignore(compile_template(@xlsx.write(book)[:], "Quote", header_row=2))
    false
  } catch {
    InvalidTemplate(message) => message.contains("includes the header")
    _ => false
  }
  assert_true(intersects)
}

///|
test "approved rules survive XLSX roundtrip and ignore submitted rules" {
  let approved = approved_workbook()
  let template = compile_template(@xlsx.write(approved)[:], "Quote")
  let returned = @xlsx.Workbook::new()
  let sheet = returned.add_sheet("Quote")
  sheet.add_data_validation_list("A2:A3", ["USD", "JPY"], allow_blank=true)
  sheet.set_cell("A2", "JPY")
  sheet.set_cell_value("B2", Numeric(100.0))
  sheet.set_cell_value("B3", Numeric(1.5))
  let bytes = @xlsx.write(returned)
  let findings = validate_submission(template, bytes[:])
  assert_eq(findings.map(f => f.cell + "/" + f.code), [
    "A2/invalid_value", "A3/required", "B3/invalid_value",
  ])
  assert_eq(
    findings.map(f => ToJson::to_json(f)),
    validate_submission(template, bytes[:]).map(f => ToJson::to_json(f)),
  )
  sheet.set_cell("A2", "USD")
  sheet.set_cell("A3", "EUR")
  sheet.set_cell_value("B3", Numeric(1.0))
  assert_true(
    validate_submission(template, @xlsx.write(returned)[:]).is_empty(),
  )
}

///|
test "reject unsupported dropdown sources and overlapping ranges" {
  let workbook = @xlsx.Workbook::new()
  let sheet = workbook.add_sheet("Quote")
  sheet.add_data_validation_list("D4", ["=NamedList"])
  let unsupported = try {
    ignore(compile_template(@xlsx.write(workbook)[:], "Quote"))
    false
  } catch {
    InvalidTemplate(message) => message.contains("absolute A1 dropdown source")
    _ => false
  }
  assert_true(unsupported)
  let overlapping = approved_workbook()
  overlapping.add_data_validation_list("Quote", "A3", ["USD"])
  let rejected = try {
    ignore(compile_template(@xlsx.write(overlapping)[:], "Quote"))
    false
  } catch {
    InvalidTemplate(message) => message.contains("Overlapping")
    _ => false
  }
  assert_true(rejected)
}

///|
test "static dropdown dictionaries come only from the approved workbook" {
  let approved = @xlsx.Workbook::new()
  let sheet = approved.add_sheet("Quote")
  let dictionary = approved.add_sheet("Buyer's Codes")
  dictionary.set_cell("A1", "EUR")
  dictionary.set_cell("B1", "SEK")
  sheet.set_cell("D1", "Priority")
  sheet.add_data_validation_list("A2", ["='Buyer''s Codes'!$A$1:$B$1"])
  sheet.add_data_validation_list("B2", ["=$D$1"])
  let template = compile_template(@xlsx.write(approved)[:], "Quote")
  let returned = @xlsx.Workbook::new()
  let response = returned.add_sheet("Quote")
  let modified = returned.add_sheet("Buyer's Codes")
  modified.set_cell("B1", "JPY")
  response.set_cell("A2", "JPY")
  response.set_cell("B2", "Priority")
  assert_eq(
    validate_submission(template, @xlsx.write(returned)[:]).map(f => {
      (f.cell, f.code)
    }),
    [("A2", "invalid_value")],
  )
  response.set_cell("A2", "SEK")
  assert_true(
    validate_submission(template, @xlsx.write(returned)[:]).is_empty(),
  )
}

///|
test "dropdown ranges reject external, relative, oversized and nonliteral sources" {
  for
    (source, diagnostic) in [
      ("'[prices.xlsx]List'!$A$1", "External dropdown source"),
      ("Missing!$A$1", "Unknown dropdown source sheet"),
      ("A1:$A$2", "absolute A1"),
      ("$A$1:$B$2", "single-row or single-column"),
      ("$A$1:$A$1025", "exceeds 1024 cells"),
      ("$A$1:$A$2", "Quote!A2"),
      ("$A$3", "Quote!A3"),
      ("$A$4", "Quote!A4"),
    ] {
    let approved = @xlsx.Workbook::new()
    let sheet = approved.add_sheet("Quote")
    sheet.set_cell("A1", "EUR")
    sheet.set_cell_formula("A3", "\"EUR\"", value="EUR")
    sheet.set_cell_value("A4", Numeric(42.0))
    let rule = @xlsx.DataValidation::new(false)
    rule.set_sqref("B1")
    rule.set_sqref_drop_list(source)
    sheet.add_data_validation(rule)
    let rejected = try {
      ignore(compile_template(@xlsx.write(approved)[:], "Quote"))
      false
    } catch {
      InvalidTemplate(message) =>
        message.contains(diagnostic) && message.contains("B1")
      _ => false
    }
    assert_true(rejected, msg=source)
  }
}

///|
test "dropdown range accepts the 1024th cell and preserves literal punctuation" {
  let approved = @xlsx.Workbook::new()
  let sheet = approved.add_sheet("Quote")
  for row in 1..<=1024 {
    sheet.set_cell(@xlsx.coordinates_to_cell_name(4, row), row.to_string())
  }
  sheet.add_data_validation_list("A2", ["=$D$1:$D$1024"])
  sheet.add_data_validation_list("B2", ["Ready!", "Review"])
  let template = compile_template(@xlsx.write(approved)[:], "Quote")
  sheet.set_cell("A2", "1024")
  sheet.set_cell("B2", "Ready!")
  assert_true(
    validate_submission(template, @xlsx.write(approved)[:]).is_empty(),
  )
}

///|
test "malformed workbook, missing sheet and formulas remain distinguishable" {
  let template = compile_template(@xlsx.write(approved_workbook())[:], "Quote")
  let malformed = try {
    ignore(validate_submission(template, b"broken"[:]))
    false
  } catch {
    _ => true
  }
  assert_true(malformed)
  let book = @xlsx.Workbook::new()
  book.add_sheet("Other") |> ignore
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:])[0].code,
    "missing_sheet",
  )
  let sheet = book.add_sheet("Quote")
  sheet.set_cell_formula("A2", "\"USD\"", value="USD")
  sheet.set_cell("A3", "USD")
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:])[0].code,
    "formula_not_supported",
  )
}
