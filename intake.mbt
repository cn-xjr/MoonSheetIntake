///|
pub(all) suberror IntakeError {
  InvalidTemplate(String)
}

///|
priv enum Constraint {
  Options(Array[String])
  WholeBetween(Int32, Int32)
}

///|
priv struct Rule {
  reference : String
  allow_blank : Bool
  constraint : Constraint
}

///|
pub struct Template {
  priv sheet : String
  priv rules : Array[Rule]
  priv headers : Array[(String, String)]
}

///|
#derive(ToJson)
pub(all) struct Finding {
  sheet : String
  cell : String
  code : String
  expected : String
}

///|
fn compile_constraint(
  rule : @xlsx.DataValidation,
) -> Constraint raise IntakeError {
  match (rule.validation_type, rule.operator) {
    ("list", _) => {
      let formula = rule.formula1
      guard formula.length() >= 2 &&
        formula.has_prefix("\"") &&
        formula.has_suffix("\"") &&
        rule.formula2.is_empty() else {
        raise InvalidTemplate("Expected a literal dropdown at " + rule.sqref)
      }
      let body = formula[1:formula.length() - 1].to_owned()
      guard !body.contains("\"") else {
        raise InvalidTemplate("Unsupported quoted dropdown at " + rule.sqref)
      }
      let options = body.split(",").map(s => s.to_owned()).to_array()
      if options.any(s => s.is_empty()) {
        raise InvalidTemplate("Empty dropdown option at " + rule.sqref)
      }
      Options(options)
    }
    ("whole", "between" | "") => {
      let lo = @string.parse_int(rule.formula1) catch {
        _ =>
          raise InvalidTemplate(
            "Expected an integer lower bound at " + rule.sqref,
          )
      }
      let hi = @string.parse_int(rule.formula2) catch {
        _ =>
          raise InvalidTemplate(
            "Expected an integer upper bound at " + rule.sqref,
          )
      }
      guard lo <= hi else {
        raise InvalidTemplate("Reversed bounds at " + rule.sqref)
      }
      WholeBetween(lo, hi)
    }
    _ =>
      raise InvalidTemplate(
        "Unsupported validation at " +
        rule.sqref +
        ": " +
        rule.validation_type +
        "/" +
        rule.operator,
      )
  }
}

///|
fn bounds(reference : String) -> (Int32, Int32) raise {
  let (column, row) = @xlsx.cell_name_to_coordinates(reference)
  guard column >= 1 && column <= 16_384 && row >= 1 && row <= 1_048_576 else {
    raise InvalidTemplate("Cell coordinate outside XLSX limits: " + reference)
  }
  (column, row)
}

///|
/// Compile the explicitly selected sheet of the approved workbook.
/// Supports literal dropdowns and inclusive signed 32-bit integer bounds.
pub fn compile_template(
  bytes : BytesView,
  sheet : String,
  header_row? : Int32,
) -> Template raise {
  let workbook = @xlsx.read(bytes)
  guard workbook.sheet(sheet) is Some(worksheet) else {
    raise InvalidTemplate("Missing template sheet " + sheet)
  }
  let rules : Array[Rule] = []
  let seen : Map[String, Unit] = Map([])
  let columns : Map[Int32, Unit] = Map([])
  if header_row is Some(row) && (row < 1 || row > 1_048_576) {
    raise InvalidTemplate("Header row is outside XLSX limits")
  }
  for definition in worksheet.get_data_validations() {
    let constraint = compile_constraint(definition)
    for block in definition.sqref.split(" ") {
      if block.is_empty() {
        continue
      }
      let (first, last) = match block.split(":").to_array() {
        [one] => (one.to_owned(), one.to_owned())
        [lo, hi] => (lo.to_owned(), hi.to_owned())
        _ => raise InvalidTemplate("Malformed range " + block.to_owned())
      }
      let (left, top) = bounds(first)
      let (right, bottom) = bounds(last)
      guard left <= right && top <= bottom else {
        raise InvalidTemplate("Reversed range " + block.to_owned())
      }
      if header_row is Some(row) && top <= row && row <= bottom {
        raise InvalidTemplate(
          "Validation range includes the header row at " + block.to_owned(),
        )
      }
      let count = (right - left + 1).to_int64() * (bottom - top + 1).to_int64()
      guard count + rules.length().to_int64() <= 100_000L else {
        raise InvalidTemplate("Template exceeds 100000 validated cells")
      }
      for row in top..<=bottom {
        for column in left..<=right {
          columns[column] = ()
          let reference = @xlsx.coordinates_to_cell_name(column, row)
          if seen.contains(reference) {
            raise InvalidTemplate("Overlapping rules at " + reference)
          }
          seen[reference] = ()
          rules.push({
            reference,
            allow_blank: definition.allow_blank,
            constraint,
          })
        }
      }
    }
    if definition.sqref.trim().is_empty() {
      raise InvalidTemplate("Validation rule has no cell range")
    }
  }
  guard !rules.is_empty() else {
    raise InvalidTemplate("No supported validation rules on sheet " + sheet)
  }
  rules.sort_by((a, b) => a.reference.compare(b.reference))
  let headers : Array[(String, String)] = []
  if header_row is Some(row) {
    let sorted = columns.keys().to_array()
    sorted.sort()
    let labels : Map[String, Unit] = Map([])
    for column in sorted {
      let cell = @xlsx.coordinates_to_cell_name(column, row)
      guard worksheet.get_cell_formula(cell) is None &&
        worksheet.get_cell_value_raw(cell) is Some(String(label)) &&
        !label.trim().is_empty() else {
        raise InvalidTemplate("Expected a literal column header at " + cell)
      }
      if labels.contains(label) {
        raise InvalidTemplate("Duplicate column header at " + cell)
      }
      labels[label] = ()
      headers.push((cell, label))
    }
  }
  { sheet: worksheet.name(), rules, headers, }
}

///|
fn Constraint::expected(self : Constraint) -> String {
  match self {
    Options(options) => Json::array(options.map(Json::string)).stringify()
    WholeBetween(lo, hi) => "integer from \{lo} through \{hi}"
  }
}

///|
fn Rule::check(self : Rule, cell : @xlsx.CellValue?) -> String? {
  match cell {
    None | Some(String("")) =>
      if self.allow_blank {
        None
      } else {
        Some("required")
      }
    Some(value) => {
      let accepted = match (self.constraint, value) {
        (Options(options), String(text)) => options.contains(text)
        (WholeBetween(lo, hi), Numeric(number)) =>
          number >= lo.to_double() &&
          number <= hi.to_double() &&
          number == number.to_int().to_double()
        _ => false
      }
      if accepted {
        None
      } else {
        Some("invalid_value")
      }
    }
  }
}

///|
/// Check stored cell values against the approved template. Findings omit
/// submitted values and always identify the original worksheet address.
pub fn validate_submission(
  template : Template,
  bytes : BytesView,
) -> Array[Finding] raise {
  let workbook = @xlsx.read(bytes)
  guard workbook.sheet(template.sheet) is Some(sheet) &&
    sheet.name() == template.sheet else {
    return [
      {
        sheet: template.sheet,
        cell: "",
        code: "missing_sheet",
        expected: template.sheet,
      },
    ]
  }
  let findings : Array[Finding] = []
  for (cell, label) in template.headers {
    if sheet.get_cell_formula(cell) is Some(_) ||
      !(sheet.get_cell_value_raw(cell) is Some(String(value)) && value == label) {
      findings.push({
        sheet: template.sheet,
        cell,
        code: "header_mismatch",
        expected: label,
      })
    }
  }
  if !findings.is_empty() {
    return findings
  }
  for rule in template.rules {
    let reference = rule.reference
    let issue = if sheet.get_cell_formula(reference) is Some(_) {
      Some("formula_not_supported")
    } else {
      rule.check(sheet.get_cell_value_raw(reference))
    }
    if issue is Some(code) {
      findings.push({
        sheet: template.sheet,
        cell: reference,
        code,
        expected: rule.constraint.expected(),
      })
    }
  }
  findings
}
