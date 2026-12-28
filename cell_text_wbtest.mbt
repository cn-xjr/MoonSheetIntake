///|
test "ST_Xstring control escapes decode once without altering literal identifiers" {
  for
    (encoded, expected) in [
      ("a_x000D_b", "a\rb"),
      ("🌙_x000d__x0008_中", "🌙\r\u0008中"),
      ("_x005F_x0041_", "_x0041_"),
      ("_x005f_x000D_", "_x000D_"),
      ("_x005F_x005F_x000D_", "_x005F_x000D_"),
      ("_x005F_x000D__x000D_", "_x000D_\r"),
      ("_x0000__x001F_", "\u0000\u001f"),
    ] {
    let decoded = decode_cell_text(encoded)
    assert_eq(decoded, expected)
    assert_eq(
      @json.parse(Json::string(decoded).stringify()),
      Json::string(expected),
    )
  }
  for
    literal in [
      "", "_x", "_x000D", "_x000G_", "_x005F_", "_x0041_", "_x0009_", "_x000A_",
      "_x🌙00_", " x\r\n ",
    ] {
    assert_eq(decode_cell_text(literal), literal)
  }
}

///|
test "approved headers, dictionary options and returned values use the same decoded text" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let dictionary = book.add_sheet("Options")
  sheet.set_cell("A1", "Item_x000D_ID")
  sheet.add_data_validation_list(
    "A2:A3",
    ["=Options!$A$1:$A$2"],
    allow_blank=false,
  )
  dictionary.set_cell("A1", "a_x000D_b")
  dictionary.set_cell("A2", "a_x005F_x000D_b")
  let template = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  let summary = describe_template(template)
  assert_eq(summary.headers[0].label, "Item\rID")
  assert_eq(summary.rules[0].operands, [
    Json::string("a\rb"),
    Json::string("a_x000D_b"),
  ])
  dictionary.set_cell("A1", "a_x000d_b")
  let equivalent = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  assert_true(compare_templates(template, equivalent).changes.is_empty())
  dictionary.set_cell("A1", "a_x005F_x000D_b")
  let changed = compile_template(@xlsx.write(book)[:], "Quote", header_row=1)
  assert_eq(compare_templates(template, changed).changes.map(c => c.cell), [
    "A2", "A3",
  ])
  sheet.set_cell("A2", "a_x000D_b")
  sheet.set_cell("A3", "a_x000d_b")
  assert_eq(
    validate_submission(template, @xlsx.write(book)[:], unique_by="Item\rID").map(f => {
        f.code
      },
    ),
    ["duplicate_row_key"],
  )
  sheet.set_cell("A3", "a_x005F_x000D_b")
  let returned = @xlsx.write(book)
  guard inspect_rows(template, returned[:], unique_by="Item\rID")
    is AcceptedRows(rows) else {
    fail("Expected distinct keys for the literal and the carriage return")
  }
  assert_true(rows[0].fields.get("Item\rID") is Some(Text("a\rb")))
  assert_true(rows[1].fields.get("Item\rID") is Some(Text("a_x000D_b")))
  guard inspect_submission(template, returned[:]) is Accepted(cells) else {
    fail("Expected typed cell export")
  }
  assert_true(cells[0].value is Text("a\rb"))
  assert_true(cells[1].value is Text("a_x000D_b"))
}
