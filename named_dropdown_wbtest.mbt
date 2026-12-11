///|
test "local defined names shadow global names and approval snapshots the dictionary" {
  let approved = @xlsx.Workbook::new()
  let quote = approved.add_sheet("Quote")
  let shipping = approved.add_sheet("Shipping")
  let catalog = approved.add_sheet("Code List")
  catalog.set_cell("A1", "USD")
  catalog.set_cell("B1", "EUR")
  quote.add_data_validation_list("A2", ["=codes"], allow_blank=false)
  shipping.add_data_validation_list("A2", ["=Codes"], allow_blank=false)
  approved.set_defined_name(
    @xlsx.DefinedName::new("Codes", "='Code List'!$A$1"),
  )
  approved.set_defined_name(
    @xlsx.DefinedName::new("Codes", "='code list'!$B$1", scope="Quote"),
  )
  let approved_bytes = @xlsx.write(approved)
  let quote_policy = compile_template(approved_bytes[:], "Quote")
  let shipping_policy = compile_template(approved_bytes[:], "Shipping")
  catalog.set_cell("B1", "JPY")
  quote.set_cell("A2", "JPY")
  shipping.set_cell("A2", "USD")
  let returned = @xlsx.write(approved)
  assert_eq(validate_submission(quote_policy, returned[:]).map(f => f.code), [
    "invalid_value",
  ])
  assert_true(validate_submission(shipping_policy, returned[:]).is_empty())
  quote.set_cell("A2", "EUR")
  assert_true(
    validate_submission(quote_policy, @xlsx.write(approved)[:]).is_empty(),
  )
}

///|
test "known names with calculated or unsafe references are rejected with context" {
  for
    (target, expected) in [
      ("=OtherName", "sheet-qualified"),
      ("=OFFSET(Catalog!$A$1,0,0)", "Named dropdown"),
      ("='[Other.xlsx]Catalog'!$A$1", "External dropdown"),
      ("=Catalog!A1", "absolute A1"),
      ("=Catalog!$A$1:$B$2", "single-row or single-column"),
    ] {
    let approved = @xlsx.Workbook::new()
    let quote = approved.add_sheet("Quote")
    approved.add_sheet("Catalog").set_cell("A1", "One")
    quote.add_data_validation_list("B2", ["=Codes"])
    approved.set_defined_name(@xlsx.DefinedName::new("Codes", target))
    let rejected = try {
      ignore(compile_template(@xlsx.write(approved)[:], "Quote"))
      false
    } catch {
      InvalidTemplate(message) =>
        message.contains(expected) &&
        message.contains("Codes") &&
        message.contains("B2")
      _ => false
    }
    assert_true(rejected, msg=target)
  }
}

///|
test "duplicate names in a single scope are ambiguous even when their case differs" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  sheet.set_cell("C1", "First")
  sheet.set_cell("D1", "Second")
  sheet.add_data_validation_list("A2", ["=Codes"])
  book.set_defined_name(@xlsx.DefinedName::new("Codes", "=Quote!$C$1"))
  book.set_defined_name(@xlsx.DefinedName::new("CODES", "=Quote!$D$1"))
  let rejected = try {
    ignore(compile_template(@xlsx.write(book)[:], "Quote"))
    false
  } catch {
    InvalidTemplate(message) => message.contains("Ambiguous named dropdown")
    _ => false
  }
  assert_true(rejected)
}
