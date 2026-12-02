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
    let options = body.split(",").map(s => s.to_owned()).to_array()
    guard options.all(s => !s.is_empty()) else {
      raise InvalidTemplate("Empty dropdown option at " + location)
    }
    return options
  }
  let source = if formula.has_prefix("=") { formula[1:] } else { formula[:] }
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
        let name = sheet.name()
        label == name ||
        label == "'" + name.replace_all(old="'", new="''") + "'"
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
        sheet.get_cell_value_raw(cell) is Some(String(option)) &&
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
