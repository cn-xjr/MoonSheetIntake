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
fn policy_integer(value : Json) -> Int32? {
  guard exact_i32(value) is Some(n) && n > 0 else { return None }
  Some(n)
}

///|
// Normalize a grammar-checked decimal token before converting to Int32.
// Binary64 alone would turn 1.00000000000000001 into 1.
fn exact_i32(value : Json) -> Int32? {
  guard value is Number(_, repr=Some(token)) else { return None }
  let negative = token.has_prefix("-")
  let raw = if negative { token[1:].to_owned() } else { token }
  let end = raw.find_by(c => c == 'e' || c == 'E').unwrap_or(raw.length())
  let exponent = if end == raw.length() {
    0
  } else {
    @string.parse_int(raw[end + 1:], radix=10) catch {
      _ => return None
    }
  }
  // No mantissa within the policy byte limit can offset a larger exponent.
  guard exponent >= -65_536 && exponent <= 65_536 else { return None }
  let mantissa = raw[:end]
  let fraction = match mantissa.find(".") {
    Some(dot) => end - dot - 1
    None => 0
  }
  let digits = mantissa.replace(old=".", new="").trim_start(chars="0")
  if digits.is_empty() {
    return Some(0)
  }
  let significant = digits.trim_end(chars="0")
  let shift = exponent - fraction + (digits.length() - significant.length())
  guard !significant.is_empty() &&
    shift >= 0 &&
    significant.length() + shift <= 10 else {
    return None
  }
  let signed = (if negative { "-" } else { "" }) +
    significant.to_owned() +
    "0".repeat(shift)
  Some(@string.parse_int(signed, radix=10) catch { _ => return None })
}

///|
fn parse_sheet_policy(
  value : Json,
  context : String,
  extensions : Map[String, Json]?,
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
      "fixed" | "fields" | "conditions" | "references" if extensions
        is Some(extra) => extra[key] = fields[key]
      _ => raise InvalidTemplate("Unknown policy field " + context + "." + key)
    }
  }
  guard fields.get("sheet") is Some(String(sheet)) && !sheet.trim().is_empty() else {
    raise InvalidTemplate(context + ".sheet must be a nonempty string")
  }
  let header_row = match fields.get("header_row") {
    None => None
    Some(number) if policy_integer(number) is Some(row) && row <= 1_048_576 =>
      Some(row)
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
  parse_settings(text, None)
}

///|
fn parse_settings(
  text : StringView,
  extensions : Array[Map[String, Json]]?,
) -> Array[SheetPolicy] raise IntakeError {
  guard text.length() <= 65_536 && @utf8.encode(text).length() <= 65_536 else {
    raise InvalidTemplate("Policy exceeds 64 KiB")
  }
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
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
  guard fields.get("version") is Some(version) &&
    policy_integer(version) == Some(1) else {
    raise InvalidTemplate("Policy version must be 1")
  }
  guard fields.get("sheets") is Some(Array(sheets)) &&
    !sheets.is_empty() &&
    sheets.length() <= 64 else {
    raise InvalidTemplate("Policy must specify 1 through 64 required sheets")
  }
  sheets.mapi((index, item) => {
    let extra : Map[String, Json] = Map([])
    if extensions is Some(all) {
      all.push(extra)
    }
    parse_sheet_policy(
      item,
      "sheets[" + index.to_string() + "]",
      if extensions is Some(_) {
        Some(extra)
      } else {
        None
      },
    )
  })
}
