///|
pub(all) suberror IntakeError {
  InvalidTemplate(String)
}

///|
priv enum Constraint {
  Options(Array[String])
  Number(Bool, NumericRule)
  TextLength(NumericRule)
}

///|
priv struct Rule {
  reference : String
  column : Int32
  row : Int32
  allow_blank : Bool
  constraint : Constraint
}

///|
pub struct Template {
  priv sheet : String
  priv rules : Array[Rule]
  priv regions : Array[RuleRegion]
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
  workbook : @xlsx.Workbook,
  worksheet : @xlsx.Worksheet,
  rule : @xlsx.DataValidation,
  formula_cache : Map[String, Array[CellArea]],
) -> Constraint raise {
  match (rule.validation_type, rule.operator) {
    ("list", _) => {
      guard rule.formula2.is_empty() else {
        raise InvalidTemplate("Unexpected second list operand at " + rule.sqref)
      }
      Options(
        dropdown_options(
          workbook,
          worksheet,
          rule.formula1,
          rule.sqref,
          formula_cache,
        ),
      )
    }
    ("whole" | "decimal", _) => {
      let whole = rule.validation_type == "whole"
      Number(whole, compile_numeric_rule(rule, whole))
    }
    ("textLength", _) => TextLength(compile_numeric_rule(rule, true))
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
/// Supports static dropdowns, numeric comparisons and text length rules.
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
  let regions : Array[RuleRegion] = []
  let seen : Map[String, Unit] = Map([])
  let columns : Map[Int32, Unit] = Map([])
  let formula_cache : Map[String, Array[CellArea]] = Map([])
  if header_row is Some(row) && (row < 1 || row > 1_048_576) {
    raise InvalidTemplate("Header row is outside XLSX limits")
  }
  for definition in worksheet.get_data_validations() {
    let constraint = compile_constraint(
      workbook, worksheet, definition, formula_cache,
    )
    for block in definition.sqref.split(" ") {
      if block.is_empty() {
        continue
      }
      let { left, top, right, bottom, } = parse_area(block.to_owned())
      if header_row is Some(row) && top <= row && row <= bottom {
        raise InvalidTemplate(
          "Validation range includes the header row at " + block.to_owned(),
        )
      }
      let count = (right - left + 1).to_int64() * (bottom - top + 1).to_int64()
      guard count + rules.length().to_int64() <= 100_000L else {
        raise InvalidTemplate("Template exceeds 100000 validated cells")
      }
      let start = @xlsx.coordinates_to_cell_name(left, top)
      let end = @xlsx.coordinates_to_cell_name(right, bottom)
      regions.push({
        range: if start == end {
          start
        } else {
          start + ":" + end
        },
        first_row: top,
        first_column: left,
        allow_blank: definition.allow_blank,
        constraint,
      })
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
            column,
            row,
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
  regions.sort_by((a, b) => {
    let row_order = a.first_row.compare(b.first_row)
    if row_order == 0 {
      a.first_column.compare(b.first_column)
    } else {
      row_order
    }
  })
  let headers : Array[(String, String)] = []
  if header_row is Some(row) {
    let output_areas = cache_formula_areas(worksheet, formula_cache)
    let sorted = columns.keys().to_array()
    sorted.sort()
    let labels : Map[String, Unit] = Map([])
    for column in sorted {
      let cell = @xlsx.coordinates_to_cell_name(column, row)
      guard !is_formula_cell(worksheet, output_areas, column, row) &&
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
  { sheet: worksheet.name(), rules, regions, headers, }
}

///|
fn Constraint::expected(self : Constraint) -> String {
  match self {
    Options(options) => Json::array(options.map(Json::string)).stringify()
    Number(whole, rule) =>
      rule.describe(if whole { "integer" } else { "number" }, whole)
    TextLength(rule) => rule.describe("text length", true)
  }
}

///|
fn Rule::check(
  self : Rule,
  cell : @xlsx.CellValue?,
) -> Result[AcceptedValue, String] {
  match cell {
    None | Some(String("")) =>
      if self.allow_blank {
        Ok(if cell is None { Blank } else { Text("") })
      } else {
        Err("required")
      }
    Some(String(text)) if self.constraint is Options(options) &&
      options.contains(text) => Ok(Text(text))
    Some(String(text)) if self.constraint is TextLength(rule) => {
      let mut scalars = 0
      for _ in text.iter() {
        scalars += 1
      }
      let by_scalar = rule.accepts(scalars.to_double())
      let by_code_unit = rule.accepts(text.length().to_double())
      if by_scalar != by_code_unit {
        Err("ambiguous_text_length")
      } else if by_scalar {
        Ok(Text(text))
      } else {
        Err("invalid_value")
      }
    }
    Some(Numeric(number)) if self.constraint is Number(whole, rule) &&
      !number.is_nan() &&
      !number.is_inf() &&
      (
        !whole ||
        (
          number >= -2147483648.0 &&
          number <= 2147483647.0 &&
          number == number.to_int().to_double()
        )
      ) &&
      rule.accepts(number) => Ok(NumberValue(number))
    _ => Err("invalid_value")
  }
}

///|
/// Check stored cell values against the approved template. Findings omit
/// submitted values and always identify the original worksheet address.
pub fn validate_submission(
  template : Template,
  bytes : BytesView,
) -> Array[Finding] raise {
  evaluate_submission(template, bytes)
}

///|
fn evaluate_submission(
  template : Template,
  bytes : BytesView,
  accepted? : Array[AcceptedCell],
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
  let output_areas = formula_output_areas(sheet)
  for (cell, label) in template.headers {
    let (column, row) = bounds(cell)
    if is_formula_cell(sheet, output_areas, column, row) ||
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
    let checked = if is_formula_cell(sheet, output_areas, rule.column, rule.row) {
      Err("formula_not_supported")
    } else {
      rule.check(sheet.get_cell_value_raw(reference))
    }
    match checked {
      Ok(value) =>
        if accepted is Some(cells) {
          cells.push({ cell: reference, value, })
        }
      Err(code) =>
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
