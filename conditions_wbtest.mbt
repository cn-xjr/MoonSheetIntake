///|
test "AND and OR check typed predicates even in diagnostics mode, then recover" {
  let book = order_book()
  let sheet = book.sheet("Orders").unwrap()
  let config =
    #|,"conditions":[{"all":[{"field":"Mode","equals":"Courier"},{"field":"Qty","equals":0}],"require":"Note"},{"any":[{"field":"Qty","equals":8},{"field":"ID","equals":"002"}],"require":"Note"}]
  let p = configured(book, order_config(config))
  assert_true(inspect_workbook(p, @xlsx.write(book)[:]) is WorkbookAccepted([]))
  sheet.set_cell("D2", "Courier")
  assert_eq(rejected_cells(p, book), [("Orders", "E2", "conditional_required")])
  sheet.set_cell_value("B2", Numeric(8))
  assert_eq(rejected_cells(p, book), [("Orders", "E2", "conditional_required")])
  sheet.set_cell("E2", "ok")
  assert_true(
    inspect_workbook(p, @xlsx.write(book)[:], output=RowsBySheet)
    is WorkbookAccepted(_),
  )
  assert_true(describe_workbook_policy(p).stringify().contains("conditions"))
}

///|
test "numeric comparisons handle equality and strict boundaries" {
  let book = order_book()
  book.sheet("Orders").unwrap().set_cell_value("C2", Numeric(0))
  for op in ["lt", "le", "gt", "ge", "eq", "ne"] {
    let config =
      $|,"conditions":[{"left":"Qty","op":"\{op}","right":"Price"}]
    let p = configured(book, order_config(config))
    if ["eq", "le", "ge"].contains(op) {
      assert_true(
        inspect_workbook(p, @xlsx.write(book)[:]) is WorkbookAccepted([]),
      )
    } else {
      assert_eq(rejected_cells(p, book), [("Orders", "B2", "row_comparison")])
    }
  }
}

///|
test "invalid condition definitions fail at binding" {
  let book = order_book()
  for
    (rule, msg) in [
      ("{\"require\":\"Missing\"}", "coverage"),
      ("{\"left\":\"ID\",\"op\":\"le\",\"right\":\"Qty\"}", "numeric"),
      ("{\"all\":[],\"any\":[],\"require\":\"ID\"}", "mix"),
      (
        "{\"any\":[{\"field\":\"Qty\",\"equals\":\"0\"}],\"require\":\"ID\"}", "typed",
      ),
      ("{\"require\":\"ID\",\"right\":\"Qty\"}", "mix"),
    ] {
    config_error(book, order_config(",\"conditions\":[" + rule + "]"), msg)
  }
}
