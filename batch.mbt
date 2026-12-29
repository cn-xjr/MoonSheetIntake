///|
/// A named workbook or a read failure encountered by the caller.
pub(all) enum BatchInput {
  WorkbookFile(String, Bytes)
  FileError(String, String)
}

///|
#derive(ToJson)
pub(all) struct BatchSheet {
  sheet : String
  rows : Array[AcceptedRow]
}

///|
pub(all) struct BatchFile {
  file : String
  status : String
  findings : Array[Finding]
  error : String?
  sheets : Array[BatchSheet]?
}

///|
pub impl ToJson for BatchFile with fn to_json(self) {
  let obj : Map[String, Json] = {
    "file": Json::string(self.file),
    "status": Json::string(self.status),
    "findings": ToJson::to_json(self.findings),
  }
  if self.error is Some(message) {
    obj["error"] = Json::string(message)
  }
  if self.sheets is Some(data) {
    obj["sheets"] = ToJson::to_json(data)
  }
  Json::object(obj)
}

///|
/// File counts are mutually exclusive. A blocked file passed its own checks
/// but no data was released because another file failed.
#derive(ToJson)
pub(all) struct BatchReport {
  accepted : Int32
  blocked : Int32
  rejected : Int32
  errors : Int32
  files : Array[BatchFile]
}

///|
pub const MAX_BATCH_FILES : Int32 = 64

///|
pub const MAX_BATCH_BYTES : Int32 = 32_000_000

///|
fn batch_capacity(count : Int32, cells : Int32) -> Unit raise IntakeError {
  guard count > 0 && count <= MAX_BATCH_FILES else {
    raise InvalidTemplate("An atomic batch requires 1 through 64 files")
  }
  guard cells * count <= 200_000 else {
    raise InvalidTemplate(
      "Batch exceeds 200000 governed cells, including fixed cells",
    )
  }
}

///|
fn batch_keys(policy : WorkbookPolicy, files : Array[BatchFile]) -> Unit raise {
  for i, bound in policy.sheets {
    let labels = bound.options.unique_by
    if labels.is_empty() {
      continue
    }
    let sheet = bound.template.sheet
    let col = key_column(bound.template, labels[0])
    let first : Map[String, (Int32, String)] = Map([])
    for j, file in files {
      guard file.sheets is Some(sheets) else { continue }
      for row in sheets[i].rows {
        guard row_identity(row, labels) is Ok(key) else {
          raise InvalidTemplate("Incomplete validated key in " + sheet)
        }
        let cell = @xlsx.coordinates_to_cell_name(col, row.row)
        match first.get(key) {
          None => first[key] = (j, cell)
          Some((index, original)) => {
            let previous = files[index]
            previous.findings.push({
              sheet,
              cell: original,
              code: "duplicate_batch_key",
              expected: "unique across files, also at " +
              Json::string(file.file).stringify() +
              " " +
              cell,
            })
            file.findings.push({
              sheet,
              cell,
              code: "duplicate_batch_key",
              expected: "unique across files, first at " +
              Json::string(previous.file).stringify() +
              " " +
              original,
            })
          }
        }
      }
    }
  }
}

///|
/// Check sheet keys across locally valid workbooks and release rows only if
/// the entire batch succeeds. Files are reported in caller order.
pub fn inspect_batch(
  policy : WorkbookPolicy,
  inputs : ArrayView[BatchInput],
  include_rows~ : Bool = false,
) -> BatchReport raise {
  let mut cells = 0
  for bound in policy.sheets {
    guard bound.template.rules.is_empty() || !bound.template.headers.is_empty() else {
      raise InvalidTemplate(
        "Atomic batch requires header_row for " + bound.template.sheet,
      )
    }
    cells += bound.template.rules.length() + bound.fixed.length()
  }
  batch_capacity(inputs.length(), cells)
  let mut remaining = MAX_BATCH_BYTES
  let mut text_left = 4_000_000
  let names : Map[String, Unit] = Map([])
  let files : Array[BatchFile] = []
  for input in inputs {
    let file = match input {
      WorkbookFile(name, _) | FileError(name, _) => name
    }
    guard !file.trim().is_empty() &&
      file.length() <= 4096 &&
      !names.contains(file) else {
      raise InvalidTemplate(
        "Supply distinct nonblank batch names up to 4096 code units",
      )
    }
    names[file] = ()
    let initial : BatchFile = {
      file,
      status: "",
      findings: [],
      error: None,
      sheets: None,
    }
    match input {
      FileError(_, message) => files.push({ ..initial, error: Some(message), })
      WorkbookFile(_, bytes) => {
        guard bytes.length() <= remaining else {
          raise InvalidTemplate("Batch exceeds 32 MB of XLSX data")
        }
        remaining -= bytes.length()
        let result = inspect_workbook(policy, bytes[:], output=RowsBySheet) catch {
          error => {
            let message = match error {
              InvalidTemplate(message) => message
              WorkbookLimitExceeded(kind~, limit~, actual~) =>
                "Workbook exceeds " + kind + " limit (\{actual} > \{limit})"
              UnsupportedWorkbookSelection =>
                "Select one cell per sheet and save as XLSX"
              _ => "Cannot read XLSX workbook: " + error.to_string()
            }
            files.push({ ..initial, error: Some(message), })
            continue
          }
        }
        match result {
          WorkbookRejected(findings) => files.push({ ..initial, findings, })
          WorkbookAccepted(data) => {
            let sheets = []
            for item in data {
              guard item is SheetRows(sheet, rows) else {
                raise InvalidTemplate("Expected grouped rows")
              }
              for row in rows {
                for label, value in row.fields {
                  text_left -= label.length()
                  if value is Text(s) {
                    text_left -= s.length()
                  }
                  guard text_left >= 0 else {
                    raise InvalidTemplate(
                      "Batch exceeds 4000000 UTF-16 units of row labels and text",
                    )
                  }
                }
              }
              sheets.push({ sheet, rows, })
            }
            files.push({ ..initial, sheets: Some(sheets), })
          }
        }
      }
    }
  }
  batch_keys(policy, files)
  let errors = files.filter(f => f.error is Some(_)).length()
  let rejected = files.filter(f => !f.findings.is_empty()).length()
  let ok = errors + rejected == 0
  let accepted = if ok { files.length() } else { 0 }
  let blocked = files.length() - accepted - rejected - errors
  let reports = files.map(f => {
    let status = if f.error is Some(_) {
      "error"
    } else if !f.findings.is_empty() {
      "rejected"
    } else if ok {
      "accepted"
    } else {
      "blocked"
    }
    { ..f, status, sheets: if ok && include_rows { f.sheets } else { None }, }
  })
  { accepted, blocked, rejected, errors, files: reports, }
}
