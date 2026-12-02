///|
fn preview_fixture(reverse_order : Bool) -> Bytes raise {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Quote")
  let catalog = book.add_sheet("Catalog")
  catalog.set_cell("A1", "EUR")
  catalog.set_cell("A2", "USD")
  sheet.set_cell("A1", "Currency")
  sheet.set_cell("B1", "Amount")
  sheet.set_cell("C1", "SKU")
  let currency = @xlsx.DataValidation::new(false)
  currency.set_sqref("A2:A100")
  currency.set_sqref("A102")
  currency.set_sqref_drop_list("Catalog!$A$1:$A$2")
  let amount = @xlsx.DataValidation::new(true)
  amount.set_sqref("B2")
  amount.set_range(DoubleValue(0.25), TextValue(""), Decimal, GreaterThan)
  let sku = @xlsx.DataValidation::new(false)
  sku.set_sqref("C2")
  sku.set_range(IntValue(4), IntValue(12), TextLength, Between)
  let rules = if reverse_order {
    [sku, amount, currency]
  } else {
    [currency, amount, sku]
  }
  for rule in rules {
    sheet.add_data_validation(rule)
  }
  @xlsx.write(book)
}

///|
test "template preview resolves dropdowns and retains compact rule areas deterministically" {
  let bytes = preview_fixture(false)
  let template = compile_template(bytes[:], "Quote", header_row=1)
  let preview = describe_template(template)
  let reversed = describe_template(
    compile_template(preview_fixture(true)[:], "Quote", header_row=1),
  )
  let expected = ToJson::to_json(preview)
  assert_eq(expected, ToJson::to_json(reversed))
  json_inspect(expected, content={
    "sheet": "Quote",
    "covered_cells": 102,
    "headers": [
      { "cell": "A1", "label": "Currency" },
      { "cell": "B1", "label": "Amount" },
      { "cell": "C1", "label": "SKU" },
    ],
    "rules": [
      {
        "range": "A2:A100",
        "allow_blank": false,
        "kind": "list",
        "operator": "oneOf",
        "operands": ["EUR", "USD"],
      },
      {
        "range": "B2",
        "allow_blank": true,
        "kind": "decimal",
        "operator": "greaterThan",
        "operands": [0.25],
      },
      {
        "range": "C2",
        "allow_blank": false,
        "kind": "textLength",
        "operator": "between",
        "operands": [4, 12],
      },
      {
        "range": "A102",
        "allow_blank": false,
        "kind": "list",
        "operator": "oneOf",
        "operands": ["EUR", "USD"],
      },
    ],
  })
  preview.rules[0].operands[0] = Json::string("JPY")
  assert_eq(ToJson::to_json(describe_template(template)), expected)
  assert_true(
    describe_template(compile_template(bytes[:], "Quote")).headers.is_empty(),
  )
}
