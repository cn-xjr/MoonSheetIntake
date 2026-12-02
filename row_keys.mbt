///|
priv struct RowKey {
  row : Int32
  cell : String
  value : String
}

///|
fn key_columns(
  template : Template,
  single : String?,
  multiple : ArrayView[String],
) -> Map[Int32, Int32] raise {
  let columns : Map[Int32, Int32] = Map([])
  let labels = match single {
    Some(label) => {
      guard multiple.is_empty() else {
        raise InvalidTemplate("Choose unique_by or unique_by_columns")
      }
      [label]
    }
    None => multiple.to_owned()
  }
  for index, label in labels {
    let column = key_column(template, label)
    guard !columns.contains(column) else {
      raise InvalidTemplate("Repeated unique key header " + label)
    }
    columns[column] = index
  }
  columns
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

///|
priv struct KeyPart {
  index : Int32
  cell : String
  value : String
}

///|
fn collect_row_key(
  parts : Map[Int32, Array[KeyPart]],
  width : Int32,
) -> Array[RowKey] {
  let keys : Array[RowKey] = []
  for row, entries in parts {
    if entries.length() == width {
      entries.sort_by((a, b) => a.index.compare(b.index))
      // Each component is already encoded with its type. JSON array encoding
      // preserves component boundaries even when text has punctuation.
      let value = Json::array(entries.map(e => Json::string(e.value))).stringify()
      keys.push({ row, cell: entries[0].cell, value, })
    }
  }
  keys
}
