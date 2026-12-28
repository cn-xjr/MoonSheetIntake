///|
priv struct ColumnInfo {
  column : Int32
  numeric : Bool
}

///|
fn uniform_columns(template : Template) -> Map[String, ColumnInfo] raise {
  let rows : Map[Int32, Unit] = Map([])
  let counts : Map[Int32, Int32] = Map([])
  let numbers : Map[Int32, Int32] = Map([])
  for rule in template.rules {
    rows[rule.row] = ()
    let col = rule.column
    counts[col] = counts.get(col).unwrap_or(0) + 1
    if rule.constraint is Number(_, _) {
      numbers[col] = numbers.get(col).unwrap_or(0) + 1
    }
  }
  let result = Map([])
  for (cell, label) in template.headers {
    let (column, _) = bounds(cell)
    let n = numbers.get(column).unwrap_or(0)
    if counts.get(column) == Some(rows.length()) &&
      (n == 0 || n == rows.length()) {
      result[label] = { column, numeric: n > 0, }
    }
  }
  result
}

///|
fn column_info(
  columns : Map[String, ColumnInfo],
  name : String,
) -> ColumnInfo raise IntakeError {
  guard columns.get(name) is Some(info) else {
    raise InvalidTemplate(
      "Expected header with a consistent type and coverage in every governed row: " +
      name,
    )
  }
  info
}

///|
#derive(ToJson)
priv struct Predicate {
  field : String
  equals : Json
}

///|
priv struct RowCondition {
  any : Bool
  tests : Array[Predicate]
  field : String
  column : Int32
  op : String
  right : String
}

///|
fn RowCondition::describe(self : RowCondition) -> Json {
  let fields : Map[String, Json] = Map([])
  if !self.tests.is_empty() {
    let mode = if self.any { "any" } else { "all" }
    fields[mode] = ToJson::to_json(self.tests)
  }
  if self.op == "require" {
    fields["require"] = Json::string(self.field)
  } else {
    fields["left"] = Json::string(self.field)
    fields["op"] = Json::string(self.op)
    fields["right"] = Json::string(self.right)
  }
  Json::object(fields)
}

///|
fn bind_conditions(
  template : Template,
  raw : Json?,
) -> Array[RowCondition] raise {
  guard raw is Some(_) else { return [] }
  let columns = uniform_columns(template)
  let result = []
  let mut budget = 1_000_000
  for i, item in rule_list(raw, "conditions", 64) {
    let path = "conditions[\{i}]"
    let obj = rule_object(item, path, [
      "all", "any", "require", "left", "op", "right",
    ])
    let any = obj.contains("any")
    guard !(any && obj.contains("all")) else {
      raise InvalidTemplate(path + " cannot mix all and any")
    }
    let tests : Array[Predicate] = []
    let mode = if any { "any" } else { "all" }
    for value in rule_list(obj.get(mode), path + "." + mode, 16) {
      let clause = rule_object(value, path, ["field", "equals"])
      let field = rule_name(clause, "field", path)
      let info = column_info(columns, field)
      let equals = match clause.get("equals") {
        Some(String(s)) if !info.numeric && s != "" => Json::string(s)
        Some(Number(n, ..)) if info.numeric && !n.is_inf() && !n.is_nan() =>
          Json::number(if n == 0 { 0 } else { n })
        _ =>
          raise InvalidTemplate(
            path + ".equals needs a typed nonblank literal for " + field,
          )
      }
      tests.push({ field, equals, })
    }
    tests.sort_by((a, b) => {
      ToJson::to_json(a).stringify().compare(ToJson::to_json(b).stringify())
    })
    let (field, op, right) = if obj.contains("require") {
      guard !obj.contains("left") &&
        !obj.contains("right") &&
        !obj.contains("op") else {
        raise InvalidTemplate(path + " cannot mix require and comparison")
      }
      (rule_name(obj, "require", path), "require", "")
    } else {
      let left = rule_name(obj, "left", path)
      let right = rule_name(obj, "right", path)
      let op = rule_name(obj, "op", path)
      guard ["le", "lt", "ge", "gt", "eq", "ne"].contains(op) &&
        column_info(columns, left).numeric &&
        column_info(columns, right).numeric else {
        raise InvalidTemplate(
          path + " needs numeric headers and le, lt, ge, gt, eq or ne",
        )
      }
      (left, op, right)
    }
    let column = column_info(columns, field).column
    for rule in template.rules {
      if rule.column == column {
        budget -= tests.length() + 1
      }
    }
    guard budget >= 0 else {
      raise InvalidTemplate("Too many condition evaluations for this sheet")
    }
    result.push({ any, tests, field, column, op, right, })
  }
  result
}

///|
fn Predicate::matches(self : Predicate, row : AcceptedRow) -> Bool {
  match (row.fields[self.field], self.equals) {
    (Text(s), String(t)) => s == t
    (NumberValue(n), Number(m, ..)) => n == m
    _ => false
  }
}

///|
fn check_conditions(
  bound : BoundSheetPolicy,
  rows : Array[AcceptedRow],
  findings : Array[Finding],
) -> Unit raise {
  for row in rows {
    for rule in bound.conditions {
      let active = if rule.any {
        rule.tests.iter().any(t => t.matches(row))
      } else {
        rule.tests.iter().all(t => t.matches(row))
      }
      if !active {
        continue
      }
      let value = row.fields[rule.field]
      let required = rule.op == "require"
      let valid = if required {
        !(value is Blank || value is Text(""))
      } else {
        match (value, row.fields[rule.right]) {
          (NumberValue(a), NumberValue(b)) =>
            match rule.op {
              "le" => a <= b
              "lt" => a < b
              "gt" => a > b
              "ge" => a >= b
              "eq" => a == b
              _ => a != b
            }
          _ => false
        }
      }
      if !valid {
        findings.push({
          sheet: bound.template.sheet,
          cell: @xlsx.coordinates_to_cell_name(rule.column, row.row),
          code: if required {
            "conditional_required"
          } else {
            "row_comparison"
          },
          expected: if required {
            "nonblank " + rule.field
          } else {
            "numeric " + rule.field + " " + rule.op + " " + rule.right
          },
        })
      }
    }
  }
}
