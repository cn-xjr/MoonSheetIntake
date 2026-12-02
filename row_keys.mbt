///|
priv struct RowKey {
  row : Int32
  cell : String
  value : String
}

///|
fn key_column(template : Template, label : String) -> Int32 raise {
  guard template.headers.iter().find_first(item => item.1 == label)
    is Some((header, _)) else {
    raise InvalidTemplate("Unique key requires a bound header named " + label)
  }
  let (column, _) = bounds(header)
  let covered : Map[Int32, Unit] = Map([])
  for rule in template.rules {
    if rule.column == column {
      covered[rule.row] = ()
    }
  }
  for rule in template.rules {
    guard covered.contains(rule.row) else {
      raise InvalidTemplate(
        "Unique key " +
        label +
        " is not governed in row " +
        rule.row.to_string(),
      )
    }
  }
  column
}

///|
fn AcceptedValue::key_text(self : AcceptedValue) -> String? {
  match self {
    Blank | Text("") => None
    NumberValue(n) if n == 0.0 => Some("0")
    _ => Some(ToJson::to_json(self).stringify())
  }
}

///|
fn report_duplicate_keys(
  keys : Array[RowKey],
  sheet : String,
  findings : Array[Finding],
) -> Unit {
  keys.sort_by((left, right) => left.row.compare(right.row))
  let first : Map[String, String] = Map([])
  for key in keys {
    match first.get(key.value) {
      Some(original) =>
        findings.push({
          sheet,
          cell: key.cell,
          code: "duplicate_row_key",
          expected: "a unique key; first occurrence at " + original,
        })
      None => first[key.value] = key.cell
    }
  }
}
