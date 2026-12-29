///|
// Insert the numeric token after writing the workbook so the fixture
// generator cannot round it before the reader is exercised.
fn quantity_xml(token : String) -> Bytes raise {
  let book = order_book()
  book.sheet("Orders").unwrap().set_cell_value("B2", Numeric(1234567))
  let archive = @zip.read_all(@xlsx.write(book)[:])
  let part = "xl/worksheets/sheet1.xml"
  let xml = @utf8.decode(archive.get(part).unwrap())
  let changed = xml.replace(old="<v>1234567</v>", new="<v>" + token + "</v>")
  assert_true(changed != xml)
  ignore(archive.replace(part, @utf8.encode(changed)[:]))
  @zip.write(archive)
}

///|
test "whole fields reject fractions hidden by binary64 conversion" {
  let policy = configured(order_book(), order_config(""))
  for
    token in [
      "1.0000000000000001", "2147483647.00000001", "1E-400", "-1e-400", "1.001",
      "2147483648",
    ] {
    let bytes = quantity_xml(token)
    guard inspect_workbook(policy, bytes[:], output=RowsBySheet)
      is WorkbookRejected([issue]) else {
      fail("Expected rejection for " + token)
    }
    assert_eq((issue.cell, issue.code), ("B2", "invalid_value"))
    let files : Array[BatchInput] = [
      WorkbookFile("valid", quantity_xml("1.0E0")),
      WorkbookFile("bad", bytes),
    ]
    let result = inspect_batch(policy, files[:], include_rows=true)
    assert_eq((result.rejected, result.blocked, result.accepted), (1, 1, 0))
    assert_true(result.files.iter().all(f => f.sheets is None))
  }
  for
    (token, expected) in [
      ("0", 0.0),
      ("1.0E0", 1.0),
      ("10e-1", 1.0),
      ("2.147483647e9", 2147483647.0),
    ] {
    let bytes = quantity_xml(token)
    guard inspect_workbook(policy, bytes[:], output=RowsBySheet)
      is WorkbookAccepted([SheetRows(_, [row])]) else {
      fail("Expected acceptance for " + token)
    }
    guard row.fields["Qty"] is NumberValue(n) else { fail("Expected number") }
    assert_eq(n, expected)
  }
}

///|
test "signed limits and decimal scaling are exact" {
  for
    (literal, expected) in [
      ("-2147483648", -2147483648),
      ("2147483647", 2147483647),
      ("-21474836480e-1", -2147483648),
      ("+001.00e+0", 1),
      (".01e2", 1),
      ("-0e999999999999", 0),
      ("1" + "0".repeat(80) + "e-80", 1),
    ] {
    assert_eq(exact_decimal_i32(literal), Some(expected))
  }
  for
    literal in [
      "-2147483649", "-2147483648.00000001", "1e-400", "1e999999999999", "", ".",
      "1.e", "1e+", "1..0", "2e1.1", "--2", "0x10",
    ] {
    assert_eq(exact_decimal_i32(literal), None)
  }
}

///|
test "decimal fields retain binary64 semantics" {
  let config = order_config("").replace(old="\"whole\"", new="\"decimal\"")
  let policy = configured(order_book(), config)
  let bytes = quantity_xml("1.25")
  guard inspect_workbook(policy, bytes[:], output=RowsBySheet)
    is WorkbookAccepted([SheetRows(_, [row])]) else {
    fail("Expected a decimal")
  }
  assert_true(row.fields["Qty"] is NumberValue(1.25))
}
