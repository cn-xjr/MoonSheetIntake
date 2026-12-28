///|
fn check_input_coverage(
  template : Template,
  sheet : @xlsx.Worksheet,
  fixed : Array[FixedCell],
) -> Array[Finding] raise {
  guard template.headers.get(0) is Some((header, _)) else {
    raise InvalidTemplate("Coverage checking requires a bound header row")
  }
  let (_, header_row) = bounds(header)
  let columns : Map[Int32, Unit] = Map([])
  let covered : Map[String, Unit] = Map([])
  for rule in template.rules {
    columns[rule.column] = ()
    covered[rule.reference] = ()
  }
  for cell in fixed {
    covered[cell.address] = ()
  }
  let outside : Array[@xlsx.Cell] = []
  for cell in sheet.cells {
    if cell.row > header_row &&
      columns.contains(cell.col) &&
      !covered.contains(cell.reference) &&
      (!cell.value.is_empty() || cell.formula is Some(_)) {
      outside.push(cell)
    }
  }
  outside.sort_by((a, b) => {
    let by_row = a.row.compare(b.row)
    if by_row == 0 {
      a.col.compare(b.col)
    } else {
      by_row
    }
  })
  outside.map(cell => {
    sheet: template.sheet,
    cell: cell.reference,
    code: "input_outside_coverage",
    expected: "a rule-covered cell below the bound header",
  })
}
