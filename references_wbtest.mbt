///|
fn linked_book() -> @xlsx.Workbook raise {
  let book = order_book()
  let parent = book.add_sheet("Catalog")
  parent.set_cell("A1", "Code")
  parent.set_cell("B1", "Kind")
  parent.set_cell("A2", "001")
  parent.set_cell("B2", "Pickup")
  book
}

///|
fn linked_config(keys : String) -> String {
  let catalog =
    #|,{"sheet":"Catalog","header_row":1,"skip_empty_rows":true,"fields":[{"range":"A2:B4","type":"text","allow_blank":true}]}
  order_config(",\"references\":[{\"sheet\":\"Catalog\"," + keys + "}]") +
  catalog
}

///|
test "child declared first can reference compound parent, rejecting crossed pairs" {
  let book = linked_book()
  let catalog = book.sheet("Catalog").unwrap()
  catalog.set_cell("A3", "002")
  catalog.set_cell("B3", "Courier")
  let keys =
    #|"fields":["ID","Mode"],"target":["Code","Kind"]
  let p = configured(book, linked_config(keys))
  assert_true(describe_workbook_policy(p).stringify().contains("references"))
  assert_true(
    inspect_workbook(p, @xlsx.write(book)[:], output=RowsBySheet)
    is WorkbookAccepted([_, _]),
  )
  let orders = book.sheet("Orders").unwrap()
  orders.set_cell("D2", "Courier")
  assert_eq(rejected_cells(p, book), [("Orders", "A2", "unmatched_reference")])
  orders.set_cell("A2", "002")
  assert_true(inspect_workbook(p, @xlsx.write(book)[:]) is WorkbookAccepted([]))
}

///|
test "duplicate parent keys and incomplete active rows have precise findings" {
  let book = linked_book()
  let keys =
    #|"fields":["ID"],"target":["Code"]
  let p = configured(book, linked_config(keys))
  let sheet = book.sheet("Catalog").unwrap()
  sheet.set_cell("A3", "001")
  sheet.set_cell("B4", "missing")
  assert_eq(rejected_cells(p, book), [
    ("Catalog", "A3", "duplicate_reference_target"),
    ("Catalog", "A4", "missing_reference_key"),
  ])
}

///|
test "invalid references fail before intake" {
  let book = linked_book()
  for
    (keys, part) in [
      ("\"fields\":[\"ID\"],\"target\":[\"Kind\",\"Code\"]", "widths"),
      ("\"fields\":[\"ID\",\"ID\"],\"target\":[\"Kind\",\"Code\"]", "distinct"),
      ("\"fields\":[\"Qty\"],\"target\":[\"Code\"]", "types"),
      ("\"fields\":[\"ID\"],\"target\":[\"Bad\"]", "coverage"),
    ] {
    config_error(book, linked_config(keys), part)
  }
  config_error(
    book,
    order_config(",\"references\":[{\"sheet\":\"Missing\"}]"),
    "configured sheet",
  )
}
