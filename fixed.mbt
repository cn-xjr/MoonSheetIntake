///|
#derive(Eq)
priv enum FixedValue {
  Missing
  Literal(String)
  NumericValue(Double)
  Logical(Bool)
  DateText(String)
}

///|
priv struct FixedCell {
  address : String
  row : Int32
  column : Int32
  value : FixedValue
}

///|
fn fixed_value(
  sheet : @xlsx.Worksheet,
  layout : SheetLayout,
  cell : String,
  column : Int32,
  row : Int32,
) -> FixedValue? raise {
  if is_formula_cell(sheet, layout.formula_outputs, column, row) {
    return None
  }
  match read_input_cell(sheet, cell) {
    None => Some(Missing)
    Some(String(text)) => Some(Literal(text))
    Some(Numeric(n)) if !n.is_nan() && !n.is_inf() => Some(NumericValue(n))
    Some(Bool(flag)) => Some(Logical(flag))
    Some(Error(marked)) if marked.strip_prefix(DATE_MARK) is Some(date) =>
      Some(DateText(date.to_owned()))
    _ => None
  }
}

///|
fn configured_area(
  label : String,
  context : String,
) -> CellArea raise IntakeError {
  guard !label.is_empty() &&
    label
    .iter()
    .all(c => ('A' <= c && c <= 'Z') || ('0' <= c && c <= '9') || c == ':') else {
    raise InvalidTemplate(
      context + " requires an uppercase A1 address or rectangle",
    )
  }
  let area = parse_area(label) catch {
    _ => raise InvalidTemplate(context + " invalid A1 range " + label)
  }
  let start = @xlsx.coordinates_to_cell_name(area.left, area.top) catch {
    _ => raise InvalidTemplate(context)
  }
  let end = @xlsx.coordinates_to_cell_name(area.right, area.bottom) catch {
    _ => raise InvalidTemplate(context)
  }
  guard label == start || label == start + ":" + end else {
    raise InvalidTemplate(context + " invalid A1 range " + label)
  }
  area
}

///|
fn bind_fixed(
  sheet : @xlsx.Worksheet,
  layout : SheetLayout,
  raw : Json?,
  budget : Int32,
) -> Array[FixedCell] raise {
  guard raw is Some(value) else { return [] }
  guard value is Array(ranges) && !ranges.is_empty() else {
    raise InvalidTemplate("fixed requires a nonempty array of A1 ranges")
  }
  let cells : Array[FixedCell] = []
  let seen : Map[String, Unit] = Map([])
  for index, item in ranges {
    let path = "fixed[" + index.to_string() + "]"
    guard item is String(label) else {
      raise InvalidTemplate(path + " must be a string")
    }
    let area = configured_area(label, path)
    let count = (area.right - area.left + 1).to_int64() *
      (area.bottom - area.top + 1).to_int64()
    guard count <= (budget - cells.length()).to_int64() else {
      raise InvalidTemplate(path + " exceeds the remaining cell budget")
    }
    if layout.merge_at(area) is Some(merge) {
      raise InvalidTemplate(
        path + " intersects merged range " + merge.reference,
      )
    }
    for row in area.top..<=area.bottom {
      for column in area.left..<=area.right {
        let address = @xlsx.coordinates_to_cell_name(column, row)
        guard !seen.contains(address) else {
          raise InvalidTemplate("Repeated fixed cell " + address)
        }
        seen[address] = ()
        guard fixed_value(sheet, layout, address, column, row) is Some(value) else {
          raise InvalidTemplate(
            "Expected a literal or missing fixed cell at " + address,
          )
        }
        cells.push({ address, row, column, value, })
      }
    }
  }
  cells.sort_by((a, b) => a.address.compare(b.address))
  cells
}

///|
fn check_fixed(
  sheet : @xlsx.Worksheet,
  layout : SheetLayout,
  cells : Array[FixedCell],
  findings : Array[Finding],
) -> Unit raise {
  for cell in cells {
    let { address, column, row, value, } = cell
    let point : CellArea = {
      left: column,
      right: column,
      top: row,
      bottom: row,
    }
    if layout.merge_at(point) is Some(merge) {
      findings.push({
        sheet: sheet.name(),
        cell: address,
        code: "merged_cell",
        expected: "unmerged fixed cell at " + merge.reference,
      })
    } else if fixed_value(sheet, layout, address, column, row) != Some(value) {
      findings.push({
        sheet: sheet.name(),
        cell: address,
        code: "fixed_mismatch",
        expected: "restore the approved literal and its type at " + address,
      })
    }
  }
}
