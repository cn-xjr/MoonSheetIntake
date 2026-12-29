///|
priv struct InputDefinition {
  ranges : String
  allow_blank : Bool
  constraint : Constraint
}

///|
fn rule_object(
  value : Json,
  path : String,
  allowed : Array[String],
) -> Map[String, Json] raise IntakeError {
  guard value is Object(fields) else {
    raise InvalidTemplate(path + " must be an object")
  }
  for key, _ in fields {
    guard allowed.contains(key) else {
      raise InvalidTemplate("Unknown field " + path + "." + key)
    }
  }
  fields
}

///|
fn rule_name(
  fields : Map[String, Json],
  name : String,
  path : String,
) -> String raise IntakeError {
  guard fields.get(name) is Some(String(label)) && !label.trim().is_empty() else {
    raise InvalidTemplate(path + "." + name + " must be nonempty text")
  }
  label
}

///|
fn rule_list(
  raw : Json?,
  path : String,
  limit : Int32,
) -> Array[Json] raise IntakeError {
  guard raw is Some(value) else { return [] }
  guard value is Array(items) && !items.is_empty() && items.length() <= limit else {
    raise InvalidTemplate(
      path + " requires 1 through " + limit.to_string() + " entries",
    )
  }
  items
}

///|
fn bound_number(
  raw : Json?,
  kind : String,
  path : String,
) -> Double? raise IntakeError {
  guard raw is Some(value) else { return None }
  if kind == "decimal" {
    guard value is Number(n, ..) && !n.is_inf() && !n.is_nan() else {
      raise InvalidTemplate(path + " must be a finite decimal")
    }
    return Some(n)
  }
  guard exact_i32(value) is Some(n) else {
    raise InvalidTemplate(path + " must be a signed 32-bit integer")
  }
  if kind == "text" && n < 0 {
    raise InvalidTemplate(path + " must be a nonnegative length")
  }
  Some(n.to_double())
}

///|
fn external_constraint(
  fields : Map[String, Json],
  path : String,
) -> Constraint raise IntakeError {
  let kind = rule_name(fields, "type", path)
  guard kind == "whole" || kind == "decimal" || kind == "text" else {
    raise InvalidTemplate(path + ".type must be text, whole or decimal")
  }
  let lower = bound_number(fields.get("min"), kind, path + ".min")
  let upper = bound_number(fields.get("max"), kind, path + ".max")
  let rule : NumericRule = match (lower, upper) {
    (Some(a), Some(b)) if a > b =>
      raise InvalidTemplate(path + " has reversed bounds")
    (Some(a), Some(b)) => InRange(a, b)
    (Some(a), None) => AtLeast(a)
    (None, Some(b)) => AtMost(b)
    (None, None) => AnyFinite
  }
  if fields.contains("enum") {
    guard kind == "text" else {
      raise InvalidTemplate(path + ".enum requires text")
    }
    let options = rule_list(fields.get("enum"), path + ".enum", 1024)
    let seen : Map[String, Unit] = Map([])
    let values : Array[String] = []
    for i, item in options {
      let location = path + ".enum[" + i.to_string() + "]"
      guard item is String(text) && !text.is_empty() else {
        raise InvalidTemplate(location + " must be nonempty text")
      }
      guard !seen.contains(text) else {
        raise InvalidTemplate("Duplicate option at " + location)
      }
      guard rule.accepts(text.length().to_double()) &&
        rule.accepts(text.iter().count().to_double()) else {
        raise InvalidTemplate(location + " violates the configured text length")
      }
      seen[text] = ()
      values.push(text)
    }
    return Options(values, [])
  }
  if kind == "text" {
    TextLength(rule)
  } else {
    Number(kind == "whole", rule)
  }
}

///|
fn external_fields(raw : Json?) -> Array[InputDefinition] raise IntakeError {
  let items = rule_list(raw, "fields", 1024)
  items.mapi((index, item) => {
    let path = "fields[" + index.to_string() + "]"
    let fields = rule_object(item, path, [
      "range", "type", "min", "max", "enum", "allow_blank",
    ])
    let ranges = rule_name(fields, "range", path)
    ignore(configured_area(ranges, path + ".range"))
    {
      ranges,
      allow_blank: policy_flag(fields, "allow_blank", path),
      constraint: external_constraint(fields, path),
    }
  })
}
