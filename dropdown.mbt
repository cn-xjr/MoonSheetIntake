///|
priv enum StoredValue {
  StoredNumber(Double)
  // Days in the default date system, which starts in 1900.
  StoredDate(Double)
  StoredLogical(Bool)
}

///|
// Excel converts an answer such as 2, 10%, 9:30 or TRUE while it is entered.
// The cell then holds a number or a logical value instead of the option text.
priv struct StoredOption {
  text : String
  value : StoredValue
}

///|
fn stored_options(options : Array[String]) -> Array[StoredOption] {
  let result : Array[StoredOption] = []
  for text in options {
    if stored_value(text) is Some(value) {
      result.push({ text, value, })
    }
  }
  result
}

///|
// Only spellings with one meaning in every locale are converted. Others, such
// as 1/5/2026 or $5, still match cells that store the option as text.
fn stored_value(text : String) -> StoredValue? {
  match text.to_upper() {
    "TRUE" => return Some(StoredLogical(true))
    "FALSE" => return Some(StoredLogical(false))
    _ => ()
  }
  if number_parts(text, ":") is Some([hour, minute, .. rest]) &&
    rest.length() <= 1 {
    let second = rest.get(0).unwrap_or(0)
    guard hour < 24 && minute < 60 && second < 60 else { return None }
    let seconds = hour * 3600 + minute * 60 + second
    return Some(StoredNumber(seconds.to_double() / 86400.0))
  }
  for separator in ["-", "/"] {
    if text.find(separator) is Some(4) &&
      number_parts(text, separator) is Some([year, month, day]) {
      return date_serial(year, month, day).map(n => StoredDate(n.to_double()))
    }
  }
  plain_number(text).map(n => StoredNumber(n))
}

///|
fn number_parts(text : String, separator : String) -> Array[Int32]? {
  let parts : Array[Int32] = []
  for part in text.split(separator) {
    guard part.length() >= 1 &&
      part.length() <= 4 &&
      part.iter().all(c => '0' <= c && c <= '9') else {
      return None
    }
    parts.push(@string.parse_int(part, radix=10) catch { _ => return None })
  }
  Some(parts)
}

///|
// The two date systems only share calendar days from 1904 onwards.
fn date_serial(year : Int32, month : Int32, day : Int32) -> Int32? {
  let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
  let days_in = (m : Int32) => {
    match m {
      2 if leap => 29
      2 => 28
      4 | 6 | 9 | 11 => 30
      _ => 31
    }
  }
  guard year >= 1904 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= days_in(month) else {
    return None
  }
  let past = year - 1
  let mut days = past * 365 + past / 4 - past / 100 + past / 400 + day
  for m in 1..<month {
    days += days_in(m)
  }
  // Day 0 is 1899-12-30.
  Some(days - 693594)
}

///|
fn plain_number(text : String) -> Double? {
  let percent = text.has_suffix("%")
  let body = if percent { text[:text.length() - 1] } else { text[:] }
  let mut significant = 0
  let mut exponent = false
  for c in body {
    match c {
      '0'..<='9' =>
        if !exponent && (significant > 0 || c != '0') {
          significant += 1
        }
      'e' | 'E' if !percent => exponent = true
      '+' | '-' | '.' => ()
      _ => return None
    }
  }
  // Excel keeps 15 digits, so a longer number no longer identifies its option.
  guard significant <= 15 else { return None }
  let decimal = if percent { body.to_owned() + "e-2" } else { text }
  let value = @string.parse_double(decimal) catch { _ => return None }
  guard !value.is_nan() && !value.is_inf() else { return None }
  Some(value)
}

///|
// date_shift is 1462 when the submitted workbook counts days from 1904.
fn StoredOption::matches(
  self : StoredOption,
  cell : @xlsx.CellValue,
  date_shift : Double,
) -> Bool {
  match (self.value, cell) {
    (StoredNumber(option), Numeric(answer)) => option == answer
    (StoredDate(option), Numeric(answer)) => option == answer + date_shift
    (StoredLogical(option), Bool(answer)) => option == answer
    _ => false
  }
}

///|
// Find the approved spelling of a stored answer. A number cannot tell options
// such as 1 and 01 apart, so it then matches neither.
fn stored_answer(
  options : Array[StoredOption],
  cell : @xlsx.CellValue,
  date_shift : Double,
) -> String? {
  let mut found : String? = None
  for option in options {
    if option.matches(cell, date_shift) {
      if found is Some(text) && text != option.text {
        return None
      }
      found = Some(option.text)
    }
  }
  found
}

///|
fn dropdown_coordinate(
  cell : StringView,
  location : String,
) -> (Int32, Int32) raise {
  guard cell.split("$").to_array() is [prefix, column, row] &&
    prefix.is_empty() &&
    column.length() >= 1 &&
    column.length() <= 3 &&
    row.length() >= 1 &&
    row.length() <= 7 &&
    column.iter().all(c => ('A' <= c && c <= 'Z') || ('a' <= c && c <= 'z')) &&
    row.iter().all(c => '0' <= c && c <= '9') else {
    raise InvalidTemplate(
      "Expected an absolute A1 dropdown source at " + location,
    )
  }
  bounds(column.to_owned() + row.to_owned())
}

///|
fn dropdown_options(
  workbook : @xlsx.Workbook,
  worksheet : @xlsx.Worksheet,
  formula : String,
  location : String,
  layout_cache : Map[String, SheetLayout],
) -> Array[String] raise {
  if formula.has_prefix("\"") {
    guard formula.length() >= 2 && formula.has_suffix("\"") else {
      raise InvalidTemplate("Unclosed literal dropdown at " + location)
    }
    let body = formula[1:formula.length() - 1].to_owned()
    guard !body.contains("\"") else {
      raise InvalidTemplate("Unsupported quoted dropdown at " + location)
    }
    // Excel drops the spaces after a comma. A blank choice stays as written.
    let options = body
      .split(",")
      .map(s => {
        let text = s.trim_start(chars=" ")
        (if text.is_empty() { s } else { text }).to_owned()
      })
      .to_array()
    guard options.all(s => !s.is_empty()) else {
      raise InvalidTemplate("Empty dropdown option at " + location)
    }
    return options
  }
  let source = if formula.has_prefix("=") { formula[1:] } else { formula[:] }
  if !source.contains("$") &&
    !source.contains("!") &&
    defined_dropdown(workbook, worksheet, source.to_owned(), location)
    is Some(reference) {
    let target = reference.strip_prefix("=").unwrap_or(reference[:])
    guard target.contains("!") else {
      raise InvalidTemplate(
        "Named dropdown " +
        source.to_owned() +
        " must point to a sheet-qualified absolute A1 range at " +
        location,
      )
    }
    return read_dropdown_range(
      workbook, worksheet, target, location, layout_cache,
    ) catch {
      InvalidTemplate(message) =>
        raise InvalidTemplate(
          "Named dropdown " + source.to_owned() + ": " + message,
        )
      error => raise error
    }
  }
  read_dropdown_range(workbook, worksheet, source, location, layout_cache)
}

///|
fn defined_dropdown(
  workbook : @xlsx.Workbook,
  sheet : @xlsx.Worksheet,
  label : String,
  location : String,
) -> String? raise IntakeError {
  let key = label.to_lower()
  let scope = sheet.name().to_lower()
  let global : Array[String] = []
  let sheet_scoped : Array[String] = []
  for item in workbook.defined_names() {
    if item.name.to_lower() == key {
      if item.scope == "Workbook" {
        global.push(item.refers_to)
      } else if item.scope.to_lower() == scope {
        sheet_scoped.push(item.refers_to)
      }
    }
  }
  let candidates = if sheet_scoped.is_empty() { global } else { sheet_scoped }
  // mbtexcel represents global scope and a local scope named "Workbook"
  // with the same string, so a global-looking result can be ambiguous.
  guard candidates.length() < 2 &&
    !(sheet_scoped.is_empty() &&
    !global.is_empty() &&
    workbook.sheets().iter().any(s => s.name() == "Workbook")) else {
    raise InvalidTemplate(
      "Ambiguous named dropdown " + label + " at " + location,
    )
  }
  candidates.get(0)
}

///|
fn read_dropdown_range(
  workbook : @xlsx.Workbook,
  worksheet : @xlsx.Worksheet,
  source : StringView,
  location : String,
  layout_cache : Map[String, SheetLayout],
) -> Array[String] raise {
  let parts = source.split("!").to_array()
  let range = parts[parts.length() - 1]
  let sheet = if parts.length() == 1 {
    worksheet
  } else {
    let label = source[:source.length() - range.length() - 1].to_owned()
    guard !label.contains("[") && !label.contains("]") else {
      raise InvalidTemplate("External dropdown source at " + location)
    }
    guard workbook
      .sheets()
      .iter()
      .find_first(sheet => {
        let name = sheet.name().to_lower()
        label.to_lower() == name ||
        label.to_lower() == "'" + name.replace_all(old="'", new="''") + "'"
      })
      is Some(sheet) else {
      raise InvalidTemplate(
        "Unknown dropdown source sheet at " + location + ": " + label,
      )
    }
    sheet
  }
  let (first, last) = match range.split(":").to_array() {
    [one] => (one, one)
    [left, right] => (left, right)
    _ => raise InvalidTemplate("Malformed dropdown source range at " + location)
  }
  let (left, top) = dropdown_coordinate(first, location)
  let (right, bottom) = dropdown_coordinate(last, location)
  guard left <= right && top <= bottom && (left == right || top == bottom) else {
    raise InvalidTemplate(
      "Expected an ordered single-row or single-column dropdown source at " +
      location,
    )
  }
  guard right - left + bottom - top < 1024 else {
    raise InvalidTemplate("Dropdown source exceeds 1024 cells at " + location)
  }
  let options : Array[String] = []
  let layout = cached_layout(workbook, sheet, layout_cache)
  if layout.merge_at({ left, top, right, bottom, }) is Some(merge) {
    raise InvalidTemplate(
      "Dropdown source intersects merged range " +
      sheet.name() +
      "!" +
      merge.reference +
      " for " +
      location,
    )
  }
  for row in top..<=bottom {
    for column in left..<=right {
      let cell = @xlsx.coordinates_to_cell_name(column, row)
      guard !is_formula_cell(sheet, layout.formula_outputs, column, row) &&
        read_input_cell(sheet, cell) is Some(String(option)) &&
        !option.is_empty() else {
        raise InvalidTemplate(
          "Expected nonempty literal dropdown text at " +
          sheet.name() +
          "!" +
          cell +
          " for " +
          location,
        )
      }
      options.push(option)
    }
  }
  options
}
