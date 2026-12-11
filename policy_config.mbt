///|
/// Options for one required worksheet in a version 1 policy.
#derive(ToJson)
pub(all) struct SheetPolicy {
  sheet : String
  header_row : Int32?
  skip_empty_rows : Bool
  unique_by : Array[String]
  reject_uncovered : Bool
}

///|
fn policy_flag(
  fields : Map[String, Json],
  name : String,
  context : String,
) -> Bool raise IntakeError {
  match fields.get(name) {
    None => false
    Some(True) => true
    Some(False) => false
    _ => raise InvalidTemplate(context + "." + name + " must be a boolean")
  }
}

///|
fn parse_sheet_policy(
  value : Json,
  context : String,
) -> SheetPolicy raise IntakeError {
  guard value is Object(fields) else {
    raise InvalidTemplate(context + " must be an object")
  }
  for key, _ in fields {
    match key {
      "sheet"
      | "header_row"
      | "skip_empty_rows"
      | "unique_by"
      | "reject_uncovered" => ()
      _ => raise InvalidTemplate("Unknown policy field " + context + "." + key)
    }
  }
  guard fields.get("sheet") is Some(String(sheet)) && !sheet.trim().is_empty() else {
    raise InvalidTemplate(context + ".sheet must be a nonempty string")
  }
  let header_row = match fields.get("header_row") {
    None => None
    Some(Number(row, ..)) if row >= 1 &&
      row <= 1_048_576 &&
      row == row.to_int().to_double() => Some(row.to_int())
    _ =>
      raise InvalidTemplate(
        context + ".header_row must be an integer from 1 through 1048576",
      )
  }
  let unique_by : Array[String] = []
  match fields.get("unique_by") {
    None => ()
    Some(Array(items)) =>
      for item in items {
        guard item is String(label) && !label.trim().is_empty() else {
          raise InvalidTemplate(
            context + ".unique_by must contain nonempty strings",
          )
        }
        unique_by.push(label)
      }
    _ => raise InvalidTemplate(context + ".unique_by must be an array")
  }
  {
    sheet,
    header_row,
    unique_by,
    skip_empty_rows: policy_flag(fields, "skip_empty_rows", context),
    reject_uncovered: policy_flag(fields, "reject_uncovered", context),
  }
}

///|
/// Parse a versioned policy. Unknown and duplicate JSON fields are errors.
pub fn parse_policy(text : StringView) -> Array[SheetPolicy] raise IntakeError {
  guard text.length() <= 65_536 else {
    raise InvalidTemplate("Policy exceeds 64 KiB")
  }
  let value = @json.parse(text, reject_duplicate_keys=true) catch {
    _ =>
      raise InvalidTemplate(
        "Invalid policy JSON (check syntax and duplicate keys)",
      )
  }
  guard value is Object(fields) else {
    raise InvalidTemplate("Policy must be a JSON object")
  }
  for key, _ in fields {
    if key != "version" && key != "sheets" {
      raise InvalidTemplate("Unknown policy field " + key)
    }
  }
  guard fields.get("version") is Some(Number(1.0, ..)) else {
    raise InvalidTemplate("Policy version must be 1")
  }
  guard fields.get("sheets") is Some(Array(sheets)) &&
    !sheets.is_empty() &&
    sheets.length() <= 64 else {
    raise InvalidTemplate("Policy must specify 1 through 64 required sheets")
  }
  sheets.mapi((index, item) => {
    parse_sheet_policy(item, "sheets[" + index.to_string() + "]")
  })
}
