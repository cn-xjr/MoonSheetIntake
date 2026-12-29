///|
test "workbook changes classify settings, fixed identity, text and numeric bounds" {
  let book = order_book()
  let base = order_config(",\"fixed\":[\"F1\"]")
  let old = configured(book, base)
  book.sheet("Orders").unwrap().set_cell("F1", "secret-token")
  let updated = base
    .replace(old="\"min\":0", new="\"min\":1")
    .replace(old="20.5", new="23")
    .replace(old="\"Pickup\",\"Courier\"", new="\"Pickup\"")
    .replace(old="\"skip_empty_rows\":true", new="\"skip_empty_rows\":false")
  let next = configured(book, updated)
  let diff = compare_workbook_policies(old, next)
  assert_eq(diff.filter(d => d.impact == "tightened").length(), 6)
  assert_eq(diff.filter(d => d.impact == "loosened").length(), 3)
  assert_eq(diff[0].impact, "review")
  assert_eq(diff[10].code, "fixed_changed")
  let json = ToJson::to_json(diff).stringify()
  assert_false(json.contains("secret-token"))
  assert_eq(
    json,
    ToJson::to_json(compare_workbook_policies(old, next)).stringify(),
  )
}

///|
test "paired references, enum values, unique keys and predicates ignore order" {
  let book = linked_book()
  let base = linked_config(
    "\"fields\":[\"ID\",\"Mode\"],\"target\":[\"Code\",\"Kind\"]",
  )
  let alternate = linked_config(
    "\"fields\":[\"Mode\",\"ID\"],\"target\":[\"Kind\",\"Code\"]",
  ).replace(old="\"Pickup\",\"Courier\"", new="\"Courier\",\"Pickup\"")
  assert_true(
    compare_workbook_policies(
      configured(book, base),
      configured(book, alternate),
    ).is_empty(),
  )
  let a =
    #|,"unique_by":["ID","Qty"],"conditions":[{"all":[{"field":"Qty","equals":0},{"field":"Mode","equals":"Pickup"}],"require":"Note"}]
  let b =
    #|,"unique_by":["Qty","ID"],"conditions":[{"all":[{"field":"Mode","equals":"Pickup"},{"field":"Qty","equals":0}],"require":"Note"}]
  let p = configured(book, order_config(a))
  assert_true(
    compare_workbook_policies(p, configured(book, order_config(b))).is_empty(),
  )
  let diff = compare_workbook_policies(p, configured(book, order_config("")))
  assert_eq(diff.map(d => d.impact), ["loosened", "loosened"])
}

///|
test "added sheets and uncertain changes are not silently treated as compatible" {
  let book = linked_book()
  let old = configured(book, order_config(""))
  let next = configured(
    book,
    linked_config("\"fields\":[\"ID\"],\"target\":[\"Code\"]"),
  )
  assert_eq(compare_workbook_policies(old, next).map(d => d.code), [
    "sheet_added", "references_changed",
  ])
  assert_eq(
    constraint_impact(Number(false, Above(1)), Number(false, Below(5))),
    "review",
  )
  assert_eq(
    constraint_impact(TextLength(InRange(1, 4)), TextLength(InRange(2, 6))),
    "review",
  )
  assert_eq(
    constraint_impact(Options(["a", "b"], []), Options(["b", "c"], [])),
    "review",
  )
}
