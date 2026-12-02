///|
priv struct MergeRange {
  reference : String
  area : CellArea
}

///|
priv struct SheetLayout {
  formula_outputs : Array[CellArea]
  merges : Array[MergeRange]
}

///|
fn read_layout(
  workbook : @xlsx.Workbook,
  sheet : @xlsx.Worksheet,
) -> SheetLayout raise {
  let merges = workbook
    .get_merge_cells(sheet.name())
    .map(reference => { reference, area: parse_area(reference), })
  merges.sort_by((a, b) => a.reference.compare(b.reference))
  { formula_outputs: formula_output_areas(sheet), merges, }
}

///|
fn cached_layout(
  workbook : @xlsx.Workbook,
  sheet : @xlsx.Worksheet,
  cached : Map[String, SheetLayout],
) -> SheetLayout raise {
  let name = sheet.name()
  if cached.get(name) is Some(layout) {
    return layout
  }
  let layout = read_layout(workbook, sheet)
  cached[name] = layout
  layout
}

///|
fn SheetLayout::merge_at(self : SheetLayout, area : CellArea) -> MergeRange? {
  self.merges
  .iter()
  .find_first(merge => merge.area.first_intersection(area) is Some(_))
}

///|
fn MergeRange::governed_cell(
  self : MergeRange,
  template : Template,
) -> String? raise {
  for (cell, _) in template.headers {
    let (column, row) = bounds(cell)
    if self.area.contains(column, row) {
      return Some(cell)
    }
  }
  for region in template.regions {
    if region.area.top > self.area.bottom {
      break
    }
    if self.area.first_intersection(region.area) is Some((column, row)) {
      return Some(@xlsx.coordinates_to_cell_name(column, row))
    }
  }
  None
}
