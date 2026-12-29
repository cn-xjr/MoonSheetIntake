///|
// Edit the stored XML of the first worksheet. The workbook writer cannot
// produce these spellings by itself.
fn stored_book(changes : Array[(String, String)]) -> Bytes raise {
  let book = order_book()
  let sheet = book.sheet("Orders").unwrap()
  sheet.set_cell_value("B2", Numeric(12))
  sheet.set_cell_value("H1", Numeric(77))
  sheet.set_cell_value("E2", Numeric(88))
  let archive = @zip.read_all(@xlsx.write(book)[:])
  let part = "xl/worksheets/sheet1.xml"
  let mut xml = @utf8.decode(archive.get(part).unwrap())
  let defaults = [
    ("<c r=\"H1\"><v>77</v></c>", inline_cell("H1", "2026-12-30")),
    ("<c r=\"E2\"><v>88</v></c>", inline_cell("E2", "note")),
  ]
  for change in defaults + changes {
    let next = xml.replace(old=change.0, new=change.1)
    assert_true(next != xml, msg="Missing " + change.0)
    xml = next
  }
  ignore(archive.replace(part, @utf8.encode(xml)[:]))
  @zip.write(archive)
}

///|
fn inline_cell(cell : String, text : String) -> String {
  "<c r=\"\{cell}\" t=\"inlineStr\"><is><t>\{text}</t></is></c>"
}

///|
fn stored_policy(approved : Bytes) -> WorkbookPolicy raise {
  compile_policy(
    approved[:],
    "{\"version\":1,\"sheets\":[" + order_config(",\"fixed\":[\"H1\"]") + "]}",
  )
}

///|
fn stored_rows(policy : WorkbookPolicy, bytes : Bytes) -> String raise {
  guard inspect_workbook(policy, bytes[:], output=RowsBySheet)
    is WorkbookAccepted([SheetRows(_, rows)]) else {
    fail("Expected an accepted workbook")
  }
  ToJson::to_json(rows).stringify()
}

///|
fn stored_findings(
  policy : WorkbookPolicy,
  bytes : Bytes,
) -> Array[(String, String)] raise {
  guard inspect_workbook(policy, bytes[:]) is WorkbookRejected(findings) else {
    fail("Expected a rejected workbook")
  }
  findings.map(f => (f.cell, f.code))
}

///|
fn stored_error(bytes : Bytes, part : String) -> Unit raise {
  let policy = stored_policy(stored_book([]))
  for template in [true, false] {
    try {
      if template {
        ignore(stored_policy(bytes))
      } else {
        ignore(inspect_workbook(policy, bytes[:]))
      }
      fail("Expected an unreadable workbook for " + part)
    } catch {
      InvalidTemplate(message) =>
        assert_true(message.contains(part), msg=message)
      error => raise error
    }
  }
}

///|
test "a fixed text rejects a date or unknown type with the same spelling" {
  let approved = stored_book([])
  let policy = stored_policy(approved)
  ignore(stored_rows(policy, approved))
  let text = inline_cell("H1", "2026-12-30")
  for
    typed in [
      "<c r=\"H1\" t=\"d\"><v>2026-12-30</v></c>", "<c r=\"H1\" t=\"&#100;\"><v>2026-12-30</v></c>",
      "<c r=\"H1\" t=\"d\"><v><![CDATA[2026-12-30]]></v></c>", "<c r=\"H1\" t=\"bogus\"><v>2026-12-30</v></c>",
      "<c r=\"H1\" t=\"D\"><v>2026-12-30</v></c>", "<c r=\"H1\" t=\"e\"><v>2026-12-30</v></c>",
    ] {
    let bytes = stored_book([(text, typed)])
    assert_eq(stored_findings(policy, bytes), [("H1", "fixed_mismatch")])
    let files : Array[BatchInput] = [
      WorkbookFile("good", approved),
      WorkbookFile("typed", bytes),
    ]
    let report = inspect_batch(policy, files[:], include_rows=true)
    assert_eq((report.rejected, report.blocked, report.accepted), (1, 1, 0))
    assert_true(report.files.iter().all(f => f.sheets is None))
  }
}

///|
test "an approved date keeps its type in returns and policy comparison" {
  let text = inline_cell("H1", "2026-12-30")
  let date = stored_book([(text, "<c r=\"H1\" t=\"d\"><v>2026-12-30</v></c>")])
  let policy = stored_policy(date)
  ignore(stored_rows(policy, date))
  for
    other in [
      text,
      "<c r=\"H1\" t=\"d\"><v>2026-12-31</v></c>",
      "<c r=\"H1\" t=\"e\"><v>2026-12-30</v></c>",
      // The internal mark of a date is ordinary text in a submitted cell.
      "<c r=\"H1\" t=\"e\"><v>date:2026-12-30</v></c>",
      "<c r=\"H1\" t=\"bogus\"><v>date:2026-12-30</v></c>",
      inline_cell("H1", "date:2026-12-30"),
      "",
    ] {
    let bytes = if other == text {
      stored_book([])
    } else {
      stored_book([(text, other)])
    }
    assert_eq(stored_findings(policy, bytes), [("H1", "fixed_mismatch")])
  }
  let changes = compare_workbook_policies(
    stored_policy(stored_book([])),
    policy,
  )
  assert_eq(changes.map(c => (c.cell, c.code, c.impact)), [
    ("H1", "fixed_changed", "incompatible"),
  ])
  assert_true(compare_workbook_policies(policy, stored_policy(date)).is_empty())
  try {
    ignore(
      stored_policy(
        stored_book([(text, "<c r=\"H1\" t=\"bogus\"><v>2026-12-30</v></c>")]),
      ),
    )
    fail("Expected an unsupported approved cell")
  } catch {
    InvalidTemplate(message) =>
      assert_true(message.contains("fixed cell at H1"))
    error => raise error
  }
}

///|
test "dates and unknown types are not text input, headers or blanks" {
  let policy = stored_policy(stored_book([]))
  let note = inline_cell("E2", "note")
  for
    cell in [
      "<c r=\"E2\" t=\"d\"><v>2026-12-30</v></c>", "<c r=\"E2\" t=\"weird\"><v>note</v></c>",
      "<c r=\"E2\" t=\"weird\"><is><t>note</t></is></c>", "<c r=\"E2\" t=\"weird\"/>",
      "<c r=\"E2\" t=\"\"><v>note</v></c>",
    ] {
    assert_eq(stored_findings(policy, stored_book([(note, cell)])), [
      ("E2", "invalid_value"),
    ])
  }
  // No value is stored, so an optional date cell is still blank.
  for cell in ["<c r=\"E2\" t=\"d\"/>", "<c r=\"E2\" t=\"d\"><v></v></c>"] {
    ignore(stored_rows(policy, stored_book([(note, cell)])))
  }
  let header = stored_book([
    ("<c r=\"E1\" t=\"s\"><v>4</v></c>", "<c r=\"E1\" t=\"d\"><v>Note</v></c>"),
  ])
  assert_eq(stored_findings(policy, header), [("E1", "header_mismatch")])
}

///|
test "equivalent XML spellings of a number are read once and stay exact" {
  let policy = stored_policy(stored_book([]))
  let expected = stored_rows(policy, stored_book([]))
  assert_true(expected.contains("\"Qty\":12"))
  let quantity = "<c r=\"B2\"><v>12</v></c>"
  for
    cell in [
      "<c r=\"B2\"><v>&#49;&#50;</v></c>", "<c r=\"B2\"><v>&#x31;&#x32;</v></c>",
      "<c r=\"B2\"><v>1&#50;</v></c>", "<c r=\"B2\"><v>&#49;<!-- 7 --><![CDATA[2]]></v></c>",
      "<c r=\"B2\"><v xml:space=\"preserve\">&#49;2&#46;0</v></c>", "<c r=\"B2\" t=\"&#110;\"><v>12</v></c>",
      "<c r=\"&#66;2\" s=\"&#48;\"><v a=\">\">&#49;2</v></c>",
    ] {
    assert_eq(stored_rows(policy, stored_book([(quantity, cell)])), expected)
  }
  // Shared string indexes use the same stored value element.
  let label = "<c r=\"D2\" t=\"s\"><v>6</v></c>"
  assert_eq(
    stored_rows(
      policy,
      stored_book([(label, "<c r=\"D2\" t=\"s\"><v>&#54;</v></c>")]),
    ),
    expected,
  )
  // Decoding must not hide a fraction from the exact whole number check.
  let fraction = "<c r=\"B2\"><v>&#49;2.0000000000000000&#49;</v></c>"
  assert_eq(stored_findings(policy, stored_book([(quantity, fraction)])), [
    ("B2", "invalid_value"),
  ])
  // Literal text that looks like a reference is not decoded a second time.
  for value in ["&#38;#49;", "&amp;#49;", "<![CDATA[&#49;]]>"] {
    let bytes = stored_book([(quantity, "<c r=\"B2\"><v>" + value + "</v></c>")])
    let readable = try {
      ignore(inspect_workbook(policy, bytes[:]))
      true
    } catch {
      _ => false
    }
    assert_false(readable, msg=value)
  }
}

///|
test "digit separators and markup in stored numbers are errors" {
  for
    change in [
      ("<v>2.5</v>", "<v>1_0</v>", "Orders!C2"),
      ("<v>2.5</v>", "<v>1&#95;0</v>", "Orders!C2"),
      ("<v>2.5</v>", "<v>2<x xmlns=\"urn:x\"/>5</v>", "Orders!C2"),
      ("<v>6</v>", "<v>0_6</v>", "Orders!D2"),
    ] {
    stored_error(stored_book([(change.0, change.1)]), change.2)
  }
}

///|
test "row numbers must match every enclosed cell address" {
  for
    change in [
      ("<row r=\"2\">", "<row r=\"8\">", "Orders!A2 is stored in row 8"),
      ("<row r=\"1\">", "<row r=\"7\">", "Orders!A1 is stored in row 7"),
      ("<row r=\"2\">", "<row r=\"&#56;\">", "Orders!A2 is stored in row 8"),
      ("<c r=\"C2\">", "<c r=\"C3\">", "Orders!C3 is stored in row 2"),
      ("<c r=\"C2\"><v>2.5</v></c>", "<c r=\"C9\" s=\"0\"/>", "Orders!C9"),
      ("<row r=\"2\">", "<row r=\"two\">", "Invalid worksheet row number"),
    ] {
    stored_error(stored_book([(change.0, change.1)]), change.2)
  }
  let mixed = stored_book([
    ("<row r=\"2\">", "<row>"),
    ("<c r=\"C2\">", "<c r=\"C3\">"),
  ])
  stored_error(mixed, "Orders!C3 is stored in row 2")
  // The row number is optional and can use any equal spelling.
  let policy = stored_policy(stored_book([]))
  let expected = stored_rows(policy, stored_book([]))
  for row in ["<row>", "<row r=\"02\">", "<row r=\"&#50;\" spans=\"1:5\">"] {
    assert_eq(
      stored_rows(policy, stored_book([("<row r=\"2\">", row)])),
      expected,
    )
  }
}

///|
test "a row conflict on an unlisted sheet blocks the workbook and its batch" {
  let book = order_book()
  let other = book.add_sheet("Notes")
  other.set_cell("A5", "row check")
  let archive = @zip.read_all(@xlsx.write(book)[:])
  let part = "xl/worksheets/sheet2.xml"
  let xml = @utf8.decode(archive.get(part).unwrap())
  let moved = xml.replace(old="<row r=\"5\">", new="<row r=\"6\">")
  assert_true(moved != xml)
  let policy = configured(book, order_config(""))
  let good = @xlsx.write(book)
  ignore(archive.replace(part, @utf8.encode(moved)[:]))
  let files : Array[BatchInput] = [
    WorkbookFile("good", good),
    WorkbookFile("moved", @zip.write(archive)),
  ]
  let report = inspect_batch(policy, files[:], include_rows=true)
  assert_eq((report.errors, report.blocked, report.accepted), (1, 1, 0))
  assert_true(
    report.files[1].error.unwrap().contains("Notes!A5 is stored in row 6"),
  )
}

///|
test "checks cover prefixes, encodings and markup compatibility" {
  let policy = stored_policy(stored_book([]))
  let part = "xl/worksheets/sheet1.xml"
  let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  let sheet = (quantity : String, kind : String) => {
    let labels = ["ID", "Qty", "Price", "Mode", "Note"]
    let cells = labels.mapi((i, label) => {
      "<x:c r=\"" +
      ["A1", "B1", "C1", "D1", "E1"][i] +
      "\" t=\"str\"><x:v>" +
      label +
      "</x:v></x:c>"
    })
    "<x:worksheet xmlns:x=\"" +
    main +
    "\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" xmlns:n=\"urn:n\" mc:Ignorable=\"n\"><x:sheetData><x:row r=\"1\">" +
    cells.join("") +
    "<x:c r=\"H1\" t=\"" +
    kind +
    "\"><x:v>2026-12-30</x:v></x:c></x:row><n:row r=\"9\"><n:c r=\"A1\"/></n:row><x:row r=\"2\"><x:c r=\"A2\" t=\"str\"><x:v>caf\u{e9}</x:v></x:c><x:c r=\"B2\"><x:v>" +
    quantity +
    "</x:v></x:c><x:c r=\"C2\"><x:v>2.5</x:v></x:c><x:c r=\"D2\" t=\"str\"><x:v>Pickup</x:v></x:c></x:row></x:sheetData></x:worksheet>"
  }
  let package_bytes = (data : Bytes) => {
    let archive = @zip.read_all(stored_book([])[:])
    ignore(archive.replace(part, data[:]))
    @zip.write(archive)
  }
  let latin = (xml : String) => {
    let text = "<?xml version=\"1.0\" encoding=\"iso-8859-1\"?>" + xml
    Bytes::makei(text.length(), i => text[i].to_byte())
  }
  let encoders : Array[(String) -> Bytes] = [
    xml => @utf8.encode(xml),
    xml => @utf8.encode(xml, bom=true),
    xml => @utf16.encode(xml, bom=true, endianness=Little),
    xml => @utf16.encode(xml, bom=true, endianness=Big),
    latin,
  ]
  for encode in encoders {
    let rows = stored_rows(
      policy,
      package_bytes(encode(sheet("&#49;&#50;", "str"))),
    )
    assert_true(rows.contains("\"ID\":\"caf\u{e9}\",\"Qty\":12"), msg=rows)
    assert_eq(
      stored_findings(policy, package_bytes(encode(sheet("12", "d")))),
      [("H1", "fixed_mismatch")],
    )
  }
}

///|
fn sheet_package(data : String, tail : String) -> Bytes raise {
  let archive = @zip.read_all(@xlsx.write(order_book())[:])
  let part = "xl/worksheets/sheet1.xml"
  let xml = "<worksheet xmlns=\"\{spreadsheet_namespaces[0]}\"\{data}</sheetData>\{tail}</worksheet>"
  ignore(archive.replace(part, @utf8.encode(xml)[:]))
  @zip.write(archive)
}

///|
fn plain_cells(values : Array[String]) -> String {
  values.map(v => "<c t=\"inlineStr\"><is><t>\{v}</t></is></c>").join("")
}

///|
test "missing row and cell addresses follow their neighbours" {
  let policy = configured(order_book(), order_config(""))
  let head = plain_cells(["ID", "Qty", "Price", "Mode", "Note"])
  let row = plain_cells(["001"]) +
    "<c><v>0</v></c><c><v>2.5</v></c>" +
    plain_cells(["Pickup"])
  let expected = stored_rows(policy, @xlsx.write(order_book()))
  for
    data in [
      "><sheetData><row>\{head}</row><row>\{row}</row>",
      "><sheetData><row spans=\"1:5\">\{head}</row><row ht=\"20\">\{row}</row><row/>",
      "><sheetData><row r=\"1\">\{head}</row><row r=\"2\">\{row}</row><row spans=\"1:5\"/>",
      "><sheetData><row spans=\"1:5\">\{head}</row><row spans=\"1:5\"><c r=\"A2\" t=\"inlineStr\"><is><t>001</t></is></c><c r=\"C2\"><v>2.5</v></c>\{plain_cells(["Pickup"])}<c r=\"B2\"><v>0</v></c></row>",
    ] {
    assert_eq(stored_rows(policy, sheet_package(data, "")), expected)
  }
  // A skipped row number moves the unnumbered rows after it.
  let moved = sheet_package(
    "><sheetData><row>\{head}</row><row r=\"3\"/><row>\{row}</row>",
    "",
  )
  assert_true(stored_rows(policy, moved).contains("\"row\":4"))
  for
    item in [
      (
        "<row>\{plain_cells(["001"])}<c r=\"B5\"><v>0</v></c></row>",
        "Orders!B5 is stored in row 2",
      ),
      (
        "<row><c r=\"B2\"><v>0</v></c><c r=\"A2\"/><c><v>1</v></c></row>", "Duplicate cell Orders!B2",
      ),
    ] {
    let bytes = sheet_package("><sheetData><row>\{head}</row>\{item.0}", "")
    try {
      ignore(inspect_workbook(policy, bytes[:]))
      fail("Expected an address conflict")
    } catch {
      InvalidTemplate(message) =>
        assert_true(message.contains(item.1), msg=message)
      error => raise error
    }
  }
}

///|
test "whole column and row ranges outside the data do not block intake" {
  let policy = configured(order_book(), order_config(""))
  let head = plain_cells(["ID", "Qty", "Price", "Mode", "Note"])
  let row = plain_cells(["001"]) +
    "<c><v>0</v></c><c><v>2.5</v></c>" +
    plain_cells(["Pickup"])
  let data = "<sheetData><row>\{head}</row><row>\{row}</row>"
  let expected = stored_rows(policy, @xlsx.write(order_book()))
  for reference in ["B:B", "2:2", "$B:$D", "1:1048576", "A1:B2 C:C 7:9"] {
    let rule = "<cfRule type=\"expression\" priority=\"1\"><formula>1=1</formula></cfRule>"
    for
      parts in [
        (
          "><sheetViews><sheetView workbookViewId=\"0\"><selection sqref=\"\{reference}\"/></sheetView></sheetViews>",
          "",
        ),
        (
          ">",
          "<conditionalFormatting sqref=\"\{reference}\">\{rule}</conditionalFormatting>",
        ),
        (
          ">",
          "<dataValidations count=\"1\"><dataValidation type=\"whole\" sqref=\"\{reference}\"><formula1>1</formula1><formula2>9</formula2></dataValidation></dataValidations>",
        ),
        (
          ">",
          "<extLst><ext uri=\"{78C0D931-6437-407d-A8EE-F0AAD7539E65}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:conditionalFormattings><x14:conditionalFormatting xmlns:xm=\"http://schemas.microsoft.com/office/excel/2006/main\"><x14:cfRule type=\"expression\" priority=\"1\" id=\"{00000000-0000-0000-0000-000000000001}\"><xm:f>1=1</xm:f></x14:cfRule><xm:sqref>\{reference}</xm:sqref></x14:conditionalFormatting></x14:conditionalFormattings></ext></extLst>",
        ),
      ] {
      let bytes = sheet_package(parts.0 + data, parts.1)
      assert_eq(stored_rows(policy, bytes), expected)
    }
  }
  let filtered = sheet_package(">" + data, "<autoFilter ref=\"A:E\"/>")
  assert_eq(stored_rows(policy, filtered), expected)
  // A merge still counts as one, and other references stay invalid.
  let merged = sheet_package(
    ">" + data,
    "<mergeCells count=\"1\"><mergeCell ref=\"A:B\"/></mergeCells>",
  )
  guard inspect_workbook(policy, merged[:])
    is WorkbookRejected([{ code: "merged_cell", .. }, ..]) else {
    fail("Expected a merged column")
  }
  assert_eq(["B:7", "B:", ":B", "B", "B2:C3", "A:B:C"].map(full_reference), [
    "B:7", "B:", ":B", "B", "B2:C3", "A:B:C",
  ])
}

///|
test "read errors name the cause" {
  for
    item in [
      ("<c><v>0</v></c", "invalid XML"),
      ("<c t=\"s\"><v>900</v></c>", "unknown shared string 900"),
      ("<c s=\"900\"><v>1</v></c>", "unknown cell style 900"),
    ] {
    stored_error(sheet_package("><sheetData><row>\{item.0}</row>", ""), item.1)
  }
}
