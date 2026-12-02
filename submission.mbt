///|
/// Stored value of an accepted cell. An absent cell is distinct from empty text.
pub(all) enum AcceptedValue {
  Blank
  Text(String)
  NumberValue(Double)
}

///|
pub impl ToJson for AcceptedValue with fn to_json(self) {
  match self {
    Blank => Json::null()
    Text(value) => Json::string(value)
    NumberValue(value) => Json::number(value)
  }
}

///|
/// A governed cell in the selected worksheet.
#derive(ToJson)
pub(all) struct AcceptedCell {
  cell : String
  value : AcceptedValue
}

///|
/// Data for an accepted workbook, or findings for a rejected workbook.
pub(all) enum Submission {
  Accepted(Array[AcceptedCell])
  Rejected(Array[Finding])
}

///|
/// Check and extract governed cells in stable address order.
/// Unreadable input raises an error. Rejected workbooks expose no partial data.
///
/// ```mbt check
/// test {
///   let import_cells = fn(
///     template : @moonsheetintake.Template,
///     bytes : Bytes,
///   ) raise {
///     match @moonsheetintake.inspect_submission(template, bytes[:]) {
///       Accepted(cells) => cells
///       Rejected(_) => fail("Submission needs correction")
///     }
///   }
///   ignore(import_cells)
/// }
/// ```
pub fn inspect_submission(
  template : Template,
  bytes : BytesView,
  skip_empty_rows~ : Bool = false,
  unique_by? : String,
  unique_by_columns~ : ArrayView[String] = [],
  reject_uncovered~ : Bool = false,
) -> Submission raise {
  let cells : Array[AcceptedCell] = []
  let findings = evaluate_submission(
    template,
    bytes,
    skip_empty_rows~,
    unique_by?,
    unique_by_columns~,
    reject_uncovered~,
    accepted=cells,
  )
  if findings.is_empty() {
    Accepted(cells)
  } else {
    Rejected(findings)
  }
}
