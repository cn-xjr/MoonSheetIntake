///|
test "a duplicate identifies both workbooks, blocks peers, and recovers after correction" {
  let book = order_book()
  let policy = configured(book, order_config(",\"unique_by\":[\"ID\",\"Qty\"]"))
  let first = @xlsx.write(book)
  let orders = book.sheet("Orders").unwrap()
  orders.set_cell_value("B2", Numeric(1))
  let other = @xlsx.write(book)
  let inputs : Array[BatchInput] = [
    WorkbookFile("供应.商.xlsx", first),
    WorkbookFile("b", other),
    WorkbookFile("c", first),
  ]
  let report = inspect_batch(policy, inputs[:], include_rows=true)
  assert_eq(
    (report.accepted, report.blocked, report.rejected, report.errors),
    (0, 1, 2, 0),
  )
  assert_eq(report.files.map(f => f.status), ["rejected", "blocked", "rejected"])
  assert_true(report.files[0].findings[0].expected.contains("\"c\" A2"))
  assert_true(report.files[2].findings[0].expected.contains("供应.商.xlsx"))
  assert_false(ToJson::to_json(report).stringify().contains("\"sheets\""))
  orders.set_cell("A2", "002")
  inputs[2] = WorkbookFile("c", @xlsx.write(book))
  let clean = inspect_batch(policy, inputs[:], include_rows=true)
  assert_eq(clean.accepted, 3)
  assert_true(
    clean.files[1].sheets.unwrap()[0].rows[0].fields["Qty"] is NumberValue(1),
  )
  assert_true(
    inspect_batch(policy, inputs[:]).files.iter().all(f => f.sheets is None),
  )
}

///|
test "mixed failures distinguish errors from rejected and blocked inputs" {
  let book = order_book()
  let policy = configured(book, order_config(""))
  let first = @xlsx.write(book)
  book.sheet("Orders").unwrap().set_cell("D2", "Bad")
  let inputs : Array[BatchInput] = [
    FileError("a", "unreadable"),
    WorkbookFile("b", b"not a zip"),
    WorkbookFile("c", @xlsx.write(book)),
    WorkbookFile("d", first),
  ]
  let report = inspect_batch(policy, inputs[:], include_rows=true)
  assert_eq(
    (report.accepted, report.blocked, report.rejected, report.errors),
    (0, 1, 1, 2),
  )
  assert_true(report.files.iter().all(f => f.sheets is None))
  assert_eq(report.files[2].findings[0].cell, "D2")
}

///|
test "batch limits at the boundaries and repeated file labels" {
  for count in [63, 64] {
    batch_capacity(count, 3125)
  }
  for cells in [99999, 100000] {
    batch_capacity(2, cells)
  }
  for (count, cells) in [(65, 1), (0, 1), (3, 100000), (64, 3126)] {
    try {
      batch_capacity(count, cells)
      fail("expected capacity failure")
    } catch {
      InvalidTemplate(_) => ()
      err => raise err
    }
  }
  let p = configured(order_book(), order_config(""))
  let both : Array[BatchInput] = [
    FileError("a", "failure"),
    FileError("a", "again"),
  ]
  try {
    ignore(inspect_batch(p, both[:]))
    fail("expected duplicate name error")
  } catch {
    InvalidTemplate(msg) => assert_true(msg.contains("distinct"))
    err => raise err
  }
}

///|
test "a fixed-only cover sheet needs no artificial header for a batch" {
  let book = order_book()
  book.add_sheet("Cover").set_cell("A1", "edition")
  let p = configured(
    book,
    order_config("") + ",{\"sheet\":\"Cover\",\"fixed\":[\"A1\"]}",
  )
  let files : Array[BatchInput] = [WorkbookFile("a", @xlsx.write(book))]
  let result = inspect_batch(p, files[:], include_rows=true)
  assert_true(result.files[0].sheets.unwrap()[1].rows.is_empty())
}
