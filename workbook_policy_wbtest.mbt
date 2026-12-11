///|
test "workbook policy includes configured sheets in order and exports only complete workbooks" {
  let approved = approved_workbook()
  let shipping = approved.add_sheet("Shipping")
  shipping.set_cell("A1", "Method")
  shipping.add_data_validation_list("A2", ["Ground"], allow_blank=false)
  let config = parse_policy(
    (
      #|{"version":1,"sheets":[{"sheet":"Shipping","header_row":1},{"sheet":"Quote","header_row":1,"skip_empty_rows":true,"unique_by":["Currency"],"reject_uncovered":true}]}
    ),
  )
  let policy = compile_workbook_policy(@xlsx.write(approved)[:], config[:])
  let returned = approved_workbook()
  let quote = returned.sheet("Quote").unwrap()
  quote.set_cell("A2", "JPY")
  guard inspect_workbook(policy, @xlsx.write(returned)[:], output=RowsBySheet)
    is WorkbookRejected(findings) else {
    fail("Expected whole-workbook rejection")
  }
  assert_eq(findings.map(f => (f.sheet, f.cell, f.code)), [
    ("Shipping", "", "missing_sheet"),
    ("Quote", "A2", "invalid_value"),
  ])
  quote.set_cell("A2", "USD")
  let returned_shipping = returned.add_sheet("Shipping")
  returned_shipping.set_cell("A1", "Method")
  returned_shipping.set_cell("A2", "Ground")
  assert_true(
    inspect_workbook(policy, @xlsx.write(returned)[:], output=RowsBySheet)
    is WorkbookAccepted([SheetRows("Shipping", [_]), SheetRows("Quote", [_])]),
  )
}

///|
test "policy rejects duplicate keys, unknown fields, nonintegral rows and unresolved key headers" {
  for
    raw in [
      "{\"version\":1,\"version\":1,\"sheets\":[{\"sheet\":\"Quote\"}]}", "{\"version\":2,\"sheets\":[{\"sheet\":\"Quote\"}]}",
      "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\",\"hdr\":1}]}", "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\",\"header_row\":1.5}]}",
      "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\",\"skip_empty_rows\":\"true\"}]}",
    ] {
    let rejected = try {
      ignore(parse_policy(raw))
      false
    } catch {
      InvalidTemplate(_) => true
      _ => false
    }
    assert_true(rejected, msg=raw)
  }
  let bytes = @xlsx.write(approved_workbook())
  for
    raw in [
      "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\"},{\"sheet\":\"quote\"}]}",
      "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\",\"header_row\":1,\"unique_by\":[\"Missing\"]}]}",
      "{\"version\":1,\"sheets\":[{\"sheet\":\"Quote\",\"reject_uncovered\":true}]}",
    ] {
    let config = parse_policy(raw)
    let rejected = try {
      ignore(compile_workbook_policy(bytes[:], config[:]))
      false
    } catch {
      InvalidTemplate(_) => true
      _ => false
    }
    assert_true(rejected, msg=raw)
  }
}
