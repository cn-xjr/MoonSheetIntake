///|
pub(all) suberror IntakeError {
  InvalidTemplate(String)
  UnsupportedWorkbookSelection
  WorkbookLimitExceeded(kind~ : String, limit~ : Int32, actual~ : Int32)
}

///|
priv enum Constraint {
  // Accepted text, then the stored forms of answers to a typed-in list.
  Options(Array[String], Array[StoredOption])
  Number(Bool, NumericRule)
  TextLength(NumericRule)
}

///|
priv struct Rule {
  reference : String
  column : Int32
  row : Int32
  definition_id : Int32
  allow_blank : Bool
  constraint : Constraint
}

///|
struct Template {
  sheet : String
  rules : Array[Rule]
  regions : Array[RuleRegion]
  headers : Array[(String, String)]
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
  layout_cache : Map[String, SheetLayout],
) -> Constraint raise {
  match (rule.validation_type, rule.operator) {
    ("list", _) => {
      guard rule.formula2.is_empty() else {
        raise InvalidTemplate("Unexpected second list operand at " + rule.sqref)
      }
      let options = dropdown_options(
        workbook,
        worksheet,
        rule.formula1,
        rule.sqref,
        layout_cache,
      )
      // Excel compares answers with a source range as text.
      let typed_in = rule.formula1.has_prefix("\"")
      Options(options, if typed_in { stored_options(options) } else { [] })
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
  let workbook = read_intake_workbook(bytes)
  compile_sheet_template(workbook, sheet, header_row, Map([]), 100_000)
}

///|
fn compile_sheet_template(
  workbook : @xlsx.Workbook,
  sheet : String,
  header_row : Int32?,
  layout_cache : Map[String, SheetLayout],
  cell_limit : Int32,
  allow_empty~ : Bool = false,
  external~ : Array[InputDefinition] = [],
) -> Template raise {
  guard workbook.sheet(sheet) is Some(worksheet) else {
    raise InvalidTemplate("Missing template sheet " + sheet)
  }
  let rules : Array[Rule] = []
  let regions : Array[RuleRegion] = []
  let seen : Map[String, Unit] = Map([])
  let columns : Map[Int32, Unit] = Map([])
  let layout = cached_layout(workbook, worksheet, layout_cache)
  if header_row is Some(row) && (row < 1 || row > 1_048_576) {
    raise InvalidTemplate("Header row is outside XLSX limits")
  }
  let definitions : Array[InputDefinition] = worksheet
    .get_data_validations()
    .map(rule => {
      ranges: rule.sqref,
      allow_blank: rule.allow_blank,
      constraint: compile_constraint(workbook, worksheet, rule, layout_cache),
    })
  definitions.append(external)
  for definition_id, definition in definitions {
    let constraint = definition.constraint
    for block in definition.ranges.split(" ") {
      if block.is_empty() {
        continue
      }
      let area = parse_area(block.to_owned())
      let { left, top, right, bottom, } = area
      if layout.merge_at(area) is Some(merge) {
        raise InvalidTemplate(
          "Validation area " +
          block.to_owned() +
          " intersects merged range " +
          merge.reference,
        )
      }
      if header_row is Some(row) && top <= row && row <= bottom {
        raise InvalidTemplate(
          "Validation range includes the header row at " + block.to_owned(),
        )
      }
      let count = (right - left + 1).to_int64() * (bottom - top + 1).to_int64()
      guard count + rules.length().to_int64() <= cell_limit.to_int64() else {
        raise InvalidTemplate(
          "Template exceeds the remaining cell budget (" +
          cell_limit.to_string() +
          ")",
        )
      }
      let start = @xlsx.coordinates_to_cell_name(left, top)
      let end = @xlsx.coordinates_to_cell_name(right, bottom)
      regions.push({
        range: if start == end {
          start
        } else {
          start + ":" + end
        },
        area,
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
            definition_id,
            allow_blank: definition.allow_blank,
            constraint,
          })
        }
      }
    }
    if definition.ranges.trim().is_empty() {
      raise InvalidTemplate("Validation rule has no cell range")
    }
  }
  guard allow_empty || !rules.is_empty() else {
    raise InvalidTemplate("No supported validation rules on sheet " + sheet)
  }
  rules.sort_by((a, b) => a.reference.compare(b.reference))
  regions.sort_by((a, b) => {
    let row_order = a.area.top.compare(b.area.top)
    if row_order == 0 {
      a.area.left.compare(b.area.left)
    } else {
      row_order
    }
  })
  let headers : Array[(String, String)] = []
  if header_row is Some(row) {
    let sorted = columns.keys().to_array()
    sorted.sort()
    let labels : Map[String, Unit] = Map([])
    for column in sorted {
      let cell = @xlsx.coordinates_to_cell_name(column, row)
      if layout.merges
        .iter()
        .find_first(merge => merge.area.contains(column, row))
        is Some(merge) {
        raise InvalidTemplate(
          "Header " + cell + " intersects merged range " + merge.reference,
        )
      }
      guard !is_formula_cell(worksheet, layout.formula_outputs, column, row) &&
        read_input_cell(worksheet, cell) is Some(String(label)) &&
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
    Options(options, _) => Json::array(options.map(Json::string)).stringify()
    Number(whole, rule) =>
      rule.describe(if whole { "integer" } else { "number" }, whole)
    TextLength(rule) => rule.describe("text length", true)
  }
}

///|
fn Rule::check(
  self : Rule,
  cell : @xlsx.CellValue?,
  date_shift : Double,
) -> Result[AcceptedValue, String] {
  match cell {
    None | Some(String("")) =>
      if self.allow_blank {
        Ok(if cell is None { Blank } else { Text("") })
      } else {
        Err("required")
      }
    Some(String(text)) if self.constraint is Options(options, _) &&
      options.contains(text) => Ok(Text(text))
    // Report the approved spelling, so keys, conditions and exports see one
    // value however the answer is stored.
    Some(answer) if self.constraint is Options(_, stored) &&
      stored_answer(stored, answer, date_shift) is Some(text) => Ok(Text(text))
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
  skip_empty_rows~ : Bool = false,
  unique_by? : String,
  unique_by_columns~ : ArrayView[String] = [],
  reject_uncovered~ : Bool = false,
) -> Array[Finding] raise {
  evaluate_submission(
    template,
    bytes,
    skip_empty_rows~,
    unique_by?,
    unique_by_columns~,
    reject_uncovered~,
  )
}

///|
fn has_stored_input(value : @xlsx.CellValue?) -> Bool {
  match value {
    None | Some(String("")) => false
    _ => true
  }
}

///|
fn evaluate_submission(
  template : Template,
  bytes : BytesView,
  skip_empty_rows~ : Bool,
  unique_by? : String,
  unique_by_columns~ : ArrayView[String],
  reject_uncovered~ : Bool,
  accepted? : Array[AcceptedCell],
) -> Array[Finding] raise {
  let unique_columns = key_columns(template, unique_by, unique_by_columns)
  let workbook = read_intake_workbook(bytes)
  evaluate_sheet(
    template,
    workbook,
    unique_columns,
    skip_empty_rows~,
    reject_uncovered~,
    accepted?,
  )
}

///|
fn evaluate_sheet(
  template : Template,
  workbook : @xlsx.Workbook,
  unique_columns : Map[Int32, Int32],
  fixed~ : Array[FixedCell] = [],
  skip_empty_rows~ : Bool,
  reject_uncovered~ : Bool,
  accepted? : Array[AcceptedCell],
) -> Array[Finding] raise {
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
  let layout = read_layout(workbook, sheet)
  for merge in layout.merges {
    if merge.governed_cell(template) is Some(cell) {
      findings.push({
        sheet: template.sheet,
        cell,
        code: "merged_cell",
        expected: "unmerged cells at " + merge.reference,
      })
    }
  }
  if !findings.is_empty() {
    return findings
  }
  check_fixed(sheet, layout, fixed, findings)
  for (cell, label) in template.headers {
    let (column, row) = bounds(cell)
    if is_formula_cell(sheet, layout.formula_outputs, column, row) ||
      !(read_input_cell(sheet, cell) is Some(String(value)) && value == label) {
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
  if reject_uncovered {
    let uncovered = check_input_coverage(template, sheet, fixed)
    if !uncovered.is_empty() {
      return uncovered
    }
  }
  let entered_rows : Map[Int32, Unit] = Map([])
  if skip_empty_rows {
    for rule in template.rules {
      if !entered_rows.contains(rule.row) &&
        (
          is_formula_cell(sheet, layout.formula_outputs, rule.column, rule.row) ||
          has_stored_input(sheet.get_cell_value_raw(rule.reference))
        ) {
        entered_rows[rule.row] = ()
      }
    }
    if entered_rows.is_empty() {
      return [
        {
          sheet: template.sheet,
          cell: "",
          code: "empty_submission",
          expected: "at least one filled row in the validation area",
        },
      ]
    }
  }
  let date_shift = if workbook.get_workbook_props().date_1904 is Some(true) {
    1462.0
  } else {
    0.0
  }
  let key_parts : Map[Int32, Array[KeyPart]] = Map([])
  for rule in template.rules {
    if skip_empty_rows && !entered_rows.contains(rule.row) {
      continue
    }
    let reference = rule.reference
    let checked = if is_formula_cell(
        sheet,
        layout.formula_outputs,
        rule.column,
        rule.row,
      ) {
      Err("formula_not_supported")
    } else {
      rule.check_cell(sheet, date_shift)
    }
    match checked {
      Ok(value) => {
        if unique_columns.get(rule.column) is Some(index) {
          match value.key_text() {
            Some(key) => {
              let part = { index, cell: reference, value: key, }
              match key_parts.get(rule.row) {
                Some(parts) => parts.push(part)
                None => key_parts[rule.row] = [part]
              }
            }
            None =>
              findings.push({
                sheet: template.sheet,
                cell: reference,
                code: "row_key_required",
                expected: "a nonempty key",
              })
          }
        }
        if accepted is Some(cells) {
          cells.push({ cell: reference, value, })
        }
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
  if !unique_columns.is_empty() {
    report_duplicate_keys(
      collect_row_key(key_parts, unique_columns.length()),
      template.sheet,
      findings,
    )
  }
  findings
}
