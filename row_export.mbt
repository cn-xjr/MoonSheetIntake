///|
/// Governed values keyed by their bound header labels, with the original Excel row.
#derive(ToJson)
pub(all) struct AcceptedRow {
  row : Int32
  fields : Map[String, AcceptedValue]
}

///|
/// Validated rows or findings from a rejected workbook.
pub(all) enum RowSubmission {
  AcceptedRows(Array[AcceptedRow])
  RejectedRows(Array[Finding])
}

///|
/// Validate a submission and group accepted cells by row and bound header.
/// Only governed fields are exported. A governed missing cell is Blank, while
/// a field with no validation rule at that row has no entry.
pub fn inspect_rows(
  template : Template,
  bytes : BytesView,
  skip_empty_rows~ : Bool = false,
  unique_by? : String,
  unique_by_columns~ : ArrayView[String] = [],
  reject_uncovered~ : Bool = false,
) -> RowSubmission raise {
  guard !template.headers.is_empty() else {
    raise InvalidTemplate("Row export requires a bound header row")
  }
  match
    inspect_submission(
      template,
      bytes,
      skip_empty_rows~,
      unique_by?,
      unique_by_columns~,
      reject_uncovered~,
    ) {
    Rejected(findings) => RejectedRows(findings)
    Accepted(cells) => AcceptedRows(group_accepted_rows(template, cells))
  }
}

///|
fn group_accepted_rows(
  template : Template,
  cells : Array[AcceptedCell],
) -> Array[AcceptedRow] raise {
  let labels : Map[Int32, String] = Map([])
  for (header, label) in template.headers {
    let (column, _) = bounds(header)
    labels[column] = label
  }
  let records : Map[Int32, Map[String, AcceptedValue]] = Map([])
  for cell in cells {
    let (column, row) = bounds(cell.cell)
    guard labels.get(column) is Some(label) else {
      raise InvalidTemplate("Missing bound header for " + cell.cell)
    }
    match records.get(row) {
      Some(fields) => fields[label] = cell.value
      None => {
        let fields : Map[String, AcceptedValue] = Map([])
        fields[label] = cell.value
        records[row] = fields
      }
    }
  }
  let rows : Array[AcceptedRow] = []
  for row, fields in records {
    rows.push({ row, fields, })
  }
  rows.sort_by((a, b) => a.row.compare(b.row))
  rows
}
