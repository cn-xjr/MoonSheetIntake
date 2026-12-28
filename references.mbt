///|
priv struct Reference {
  source : String
  fields : Array[String]
  columns : Array[Int32]
  sheet : String
  target : Array[String]
  target_columns : Array[Int32]
}

///|
fn Reference::describe(self : Reference) -> Json {
  Json::object({
    "fields": ToJson::to_json(self.fields),
    "sheet": Json::string(self.sheet),
    "target": ToJson::to_json(self.target),
  })
}

///|
fn reference_fields(
  obj : Map[String, Json],
  name : String,
  path : String,
) -> Array[String] raise IntakeError {
  let labels = []
  for item in rule_list(obj.get(name), path + "." + name, 16) {
    guard item is String(label) &&
      !label.trim().is_empty() &&
      !labels.contains(label) else {
      raise InvalidTemplate(
        path + "." + name + " needs distinct nonempty headers",
      )
    }
    labels.push(label)
  }
  guard !labels.is_empty() else {
    raise InvalidTemplate(path + " needs " + name)
  }
  labels
}

///|
fn bind_references(
  sheets : Array[BoundSheetPolicy],
  extras : Array[Map[String, Json]],
) -> Array[Reference] raise {
  let result = []
  let by_name = Map([])
  for bound in sheets {
    by_name[bound.template.sheet] = bound.template
  }
  let cache : Map[String, Map[String, ColumnInfo]] = Map([])
  let mut remaining = 1_000_000
  for i, extra in extras {
    let source = sheets[i].template.sheet
    let path = source + ".references"
    for item in rule_list(extra.get("references"), path, 32) {
      let obj = rule_object(item, path, ["fields", "sheet", "target"])
      let sheet = rule_name(obj, "sheet", path)
      guard by_name.contains(sheet) && sheet != source else {
        raise InvalidTemplate(
          path + " requires another configured sheet: " + sheet,
        )
      }
      let fields = reference_fields(obj, "fields", path)
      let target = reference_fields(obj, "target", path)
      guard fields.length() == target.length() else {
        raise InvalidTemplate(path + " key widths differ")
      }
      for name in [source, sheet] {
        let template = by_name[name]
        remaining -= template.rules.length()
        guard remaining >= 0 else {
          raise InvalidTemplate(path + " exceeds the workbook reference budget")
        }
        if !cache.contains(name) {
          cache[name] = uniform_columns(template)
        }
      }
      let columns = []
      let target_columns = []
      for j, label in fields {
        let a = column_info(cache[source], label)
        let b = column_info(cache[sheet], target[j])
        guard a.numeric == b.numeric else {
          raise InvalidTemplate(path + " mismatched key types for " + label)
        }
        columns.push(a.column)
        target_columns.push(b.column)
      }
      result.push({ source, fields, columns, sheet, target, target_columns, })
    }
  }
  result
}

///|
fn row_identity(
  row : AcceptedRow,
  labels : Array[String],
) -> Result[String, Int32] {
  let parts = []
  for i, label in labels {
    guard row.fields[label].key_text() is Some(text) else { return Err(i) }
    parts.push(Json::string(text))
  }
  Ok(Json::array(parts).stringify())
}

///|
fn check_references(
  links : Array[Reference],
  records : Map[String, Array[AcceptedRow]],
  findings : Array[Finding],
) -> Unit raise {
  for link in links {
    let first : Map[String, String] = Map([])
    for parent in [true, false] {
      let sheet = if parent { link.sheet } else { link.source }
      let labels = if parent { link.target } else { link.fields }
      let cols = if parent { link.target_columns } else { link.columns }
      for row in records[sheet] {
        match row_identity(row, labels) {
          Err(i) =>
            findings.push({
              sheet,
              cell: @xlsx.coordinates_to_cell_name(cols[i], row.row),
              code: "missing_reference_key",
              expected: "nonblank key component " + labels[i],
            })
          Ok(key) => {
            let cell = @xlsx.coordinates_to_cell_name(cols[0], row.row)
            match (parent, first.get(key)) {
              (true, None) => first[key] = cell
              (true, Some(original)) =>
                findings.push({
                  sheet,
                  cell,
                  code: "duplicate_reference_target",
                  expected: "unique target, first occurrence at " + original,
                })
              (false, None) =>
                findings.push({
                  sheet,
                  cell,
                  code: "unmatched_reference",
                  expected: "matching key in " +
                  link.sheet +
                  " " +
                  link.target.join(", "),
                })
              _ => ()
            }
          }
        }
      }
    }
  }
}
