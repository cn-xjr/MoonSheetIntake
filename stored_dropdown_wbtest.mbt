///|
fn answer_book(options : Array[String]) -> @xlsx.Workbook raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Form")
  sheet.set_cell("A1", "Answer")
  sheet.set_cell("B1", "Note")
  if !options.is_empty() {
    sheet.add_data_validation_list("A2:A3", options, allow_blank=true)
  }
  book
}

///|
fn answer_policy(
  approved : @xlsx.Workbook,
  extra : String,
) -> WorkbookPolicy raise {
  compile_policy(
    @xlsx.write(approved)[:],
    "{\"version\":1,\"sheets\":[{\"sheet\":\"Form\",\"header_row\":1,\"skip_empty_rows\":true\{extra}}]}",
  )
}

///|
// Return the exported answer, or None when the cell is rejected.
fn exported_answer(
  template : Template,
  options : Array[String],
  answer : @xlsx.CellValue,
  from_1904~ : Bool = false,
) -> String? raise {
  let book = answer_book(options)
  book.set_workbook_props(
    Some(@xlsx.WorkbookPropsOptions::with_values(date_1904=from_1904)),
  )
  book.sheet("Form").unwrap().set_cell_value("A2", answer)
  match inspect_submission(template, @xlsx.write(book)[:]) {
    Accepted([{ value: Text(text), .. }, _]) => Some(text)
    Rejected([{ cell: "A2", code: "invalid_value", .. }]) => None
    _ => fail("Expected one decided answer")
  }
}

///|
test "a typed-in list accepts the stored form of its own options" {
  let cases : Array[(Array[String], Array[(@xlsx.CellValue, String?)])] = [
    (
      ["Yes", " No", "  Not yet"],
      [
        (String("No"), Some("No")),
        (String("Not yet"), Some("Not yet")),
        (String(" No"), None),
        (String("no"), None),
      ],
    ),
    // Only the spaces after a comma are dropped.
    (["Yes ", " "], [(String("Yes "), Some("Yes ")), (String("Yes"), None)]),
    (
      ["1", "2", "-3", "0.5", "1E3"],
      [
        (Numeric(1), Some("1")),
        (Numeric(-3), Some("-3")),
        (Numeric(0.5), Some("0.5")),
        (Numeric(1000), Some("1E3")),
        (String("1"), Some("1")),
        (Numeric(1.5), None),
        (Numeric(3), None),
        (String("1.0"), None),
        (Bool(true), None),
      ],
    ),
    (["01", "02"], [(Numeric(1), Some("01")), (String("01"), Some("01"))]),
    (
      ["7%", "33.3%"],
      [
        (Numeric(0.07), Some("7%")),
        (Numeric(0.333), Some("33.3%")),
        (Numeric(7), None),
        (Numeric(0.3330001), None),
      ],
    ),
    (
      ["TRUE", "FALSE"],
      [
        (Bool(true), Some("TRUE")),
        (String("FALSE"), Some("FALSE")),
        (Numeric(1), None),
        (String("true"), None),
      ],
    ),
    (["True", "False"], [(Bool(false), Some("False"))]),
    (["TRUE"], [(Bool(false), None)]),
    (
      ["9:20", "10:30:15", "24:00"],
      [
        (Numeric(33600.0 / 86400.0), Some("9:20")),
        (Numeric(37815.0 / 86400.0), Some("10:30:15")),
        (Numeric(1), None),
        (Numeric(0.375), None),
      ],
    ),
    // One stored number for two different options proves neither.
    (
      ["1", "01", "50%", "0.5", "2", "2"],
      [
        (Numeric(1), None),
        (Numeric(0.5), None),
        (Numeric(2), Some("2")),
        (String("01"), Some("01")),
      ],
    ),
    // These spellings depend on the locale. The text itself still matches.
    (
      ["1/5/2026", "1-5", "$5", "2026-02-30", "1e400"],
      [
        (Numeric(46027), None),
        (Numeric(5), None),
        (Numeric(46083), None),
        (String("1-5"), Some("1-5")),
      ],
    ),
    // Excel would keep only 15 of these digits.
    (
      ["1234567890123456"],
      [
        (Numeric(1234567890123456), None),
        (String("1234567890123456"), Some("1234567890123456")),
      ],
    ),
  ]
  for item in cases {
    let (options, answers) = item
    let template = compile_template(
      @xlsx.write(answer_book(options))[:],
      "Form",
      header_row=1,
    )
    for answer in answers {
      assert_eq(
        exported_answer(template, options, answer.0),
        answer.1,
        msg=options.join("|") + " " + answer.1.unwrap_or("rejected"),
      )
    }
  }
}

///|
test "date options follow the date system of the submission" {
  let options = ["2026/1/5", "2024-02-29", "1904-01-01", "9999-12-31"]
  let template = compile_template(
    @xlsx.write(answer_book(options))[:],
    "Form",
    header_row=1,
  )
  // Serial numbers as Excel stores them in the 1900 system.
  for i, serial in [46027.0, 45351, 1462, 2958465] {
    assert_eq(
      exported_answer(template, options, Numeric(serial)),
      Some(options[i]),
    )
    assert_eq(
      exported_answer(template, options, Numeric(serial), from_1904=true),
      None,
    )
    assert_eq(
      exported_answer(template, options, Numeric(serial - 1462), from_1904=true),
      Some(options[i]),
    )
  }
  assert_eq(exported_answer(template, options, Numeric(46027.5)), None)
  // The flag keeps its meaning in every XML spelling.
  let book = answer_book(options)
  book.set_workbook_props(
    Some(@xlsx.WorkbookPropsOptions::with_values(date_1904=true)),
  )
  book.sheet("Form").unwrap().set_cell_value("A2", Numeric(46027))
  let archive = @zip.read_all(@xlsx.write(book)[:])
  let part = "xl/workbook.xml"
  let xml = @utf8.decode(archive.get(part).unwrap())
  let flag = "date1904=\"1\""
  assert_true(xml.contains(flag))
  for spelling in ["date1904=\"&#49;\"", "date1904='&#x74;rue'"] {
    ignore(
      archive.replace(
        part,
        @utf8.encode(xml.replace(old=flag, new=spelling))[:],
      ),
    )
    guard inspect_submission(template, @zip.write(archive)[:])
      is Rejected([{ cell: "A2", code: "invalid_value", .. }]) else {
      fail("Expected a date in the 1904 system for " + spelling)
    }
  }
}

///|
test "source ranges and policy enums still require text" {
  let source = answer_book([])
  let sheet = source.sheet("Form").unwrap()
  sheet.set_cell("D1", "1")
  sheet.set_cell("D2", " No")
  let rule = @xlsx.DataValidation::new(true)
  rule.set_sqref("A2:A3")
  rule.set_sqref_drop_list("$D$1:$D$2")
  sheet.add_data_validation(rule)
  let native = compile_template(@xlsx.write(source)[:], "Form", header_row=1)
  assert_eq(exported_answer(native, [], Numeric(1)), None)
  assert_eq(exported_answer(native, [], String("1")), Some("1"))
  assert_eq(exported_answer(native, [], String(" No")), Some(" No"))
  let policy = answer_policy(
    answer_book([]),
    ",\"fields\":[{\"range\":\"A2:A3\",\"type\":\"text\",\"enum\":[\"1\"]}]",
  )
  let book = answer_book([])
  book.sheet("Form").unwrap().set_cell_value("A2", Numeric(1))
  guard inspect_workbook(policy, @xlsx.write(book)[:])
    is WorkbookRejected([{ code: "invalid_value", .. }]) else {
    fail("Expected a policy enum to stay text")
  }
}

///|
test "conditions and keys see one value for a stored option" {
  let options = ["1", "2"]
  let policy = answer_policy(
    answer_book(options),
    ",\"unique_by\":[\"Answer\"],\"fields\":[{\"range\":\"B2:B3\",\"type\":\"text\",\"allow_blank\":true}],\"conditions\":[{\"all\":[{\"field\":\"Answer\",\"equals\":\"1\"}],\"require\":\"Note\"}]",
  )
  let form = (cells : Array[(String, @xlsx.CellValue)]) => {
    let book = answer_book(options)
    let sheet = book.sheet("Form").unwrap()
    for cell in cells {
      sheet.set_cell_value(cell.0, cell.1)
    }
    @xlsx.write(book)
  }
  let codes = (bytes : Bytes) => {
    match inspect_workbook(policy, bytes[:]) {
      WorkbookAccepted(_) => []
      WorkbookRejected(findings) => findings.map(f => (f.cell, f.code))
    }
  }
  // A guard must fire whether the answer is stored as a number or as text.
  for answer in ([Numeric(1), String("1")] : Array[@xlsx.CellValue]) {
    assert_eq(codes(form([("A2", answer)])), [("B2", "conditional_required")])
    assert_eq(codes(form([("A2", answer), ("B2", String("why"))])), [])
  }
  let mixed = form([
    ("A2", Numeric(2)),
    ("A3", String("2")),
    ("B2", String("x")),
  ])
  assert_eq(codes(mixed), [("A3", "duplicate_row_key")])
  let files : Array[BatchInput] = [
    WorkbookFile("number", form([("A2", Numeric(2))])),
    WorkbookFile("text", form([("A2", String("2"))])),
  ]
  let report = inspect_batch(policy, files[:], include_rows=true)
  assert_eq((report.rejected, report.accepted), (2, 0))
}

///|
test "policy comparison separates lists by the answers they accept" {
  let compiled = (options : Array[String]) => {
    answer_policy(answer_book(options), "")
  }
  let listed = (options : String) => {
    answer_policy(
      answer_book([]),
      ",\"fields\":[{\"range\":\"A2:A3\",\"type\":\"text\",\"allow_blank\":true,\"enum\":[\{options}]}]",
    )
  }
  assert_true(
    compare_workbook_policies(
      compiled(["Yes", " No"]),
      listed("\"No\",\"Yes\""),
    ).is_empty(),
  )
  let impacts = (old, next) => {
    compare_workbook_policies(old, next).map(c => (c.cell, c.code, c.impact))
  }
  let native = compiled(["1", "2"])
  let text = listed("\"1\",\"2\"")
  assert_eq(impacts(native, compiled(["2", "1"])), [])
  assert_eq(impacts(native, text), [
    ("A2", "constraint_changed", "tightened"),
    ("A3", "constraint_changed", "tightened"),
  ])
  assert_eq(impacts(text, native).map(c => c.2), ["loosened", "loosened"])
  assert_eq(impacts(text, compiled(["1"])).map(c => c.2), ["review", "review"])
}
