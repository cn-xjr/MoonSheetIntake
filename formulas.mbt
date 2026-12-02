///|
fn formula_output_areas(worksheet : @xlsx.Worksheet) -> Array[CellArea] raise {
  let areas : Array[CellArea] = []
  let seen : Map[String, Unit] = Map([])
  for reference in worksheet.formula_refs() {
    let (column, row) = bounds(reference)
    if worksheet.get_cell_formula_info_rc(row, column) is Some(info) &&
      info.formula_type is Some(Array | DataTable) &&
      info.range_ref is Some(range) &&
      !seen.contains(range) {
      areas.push(parse_area(range))
      seen[range] = ()
    }
  }
  areas
}

///|
fn cache_formula_areas(
  worksheet : @xlsx.Worksheet,
  cached : Map[String, Array[CellArea]],
) -> Array[CellArea] raise {
  let name = worksheet.name()
  if cached.get(name) is Some(areas) {
    return areas
  }
  let areas = formula_output_areas(worksheet)
  cached[name] = areas
  areas
}

///|
fn is_formula_cell(
  worksheet : @xlsx.Worksheet,
  output_areas : Array[CellArea],
  column : Int32,
  row : Int32,
) -> Bool raise {
  worksheet.get_cell_formula_info_rc(row, column) is Some(_) ||
  output_areas.any(area => area.contains(column, row))
}
