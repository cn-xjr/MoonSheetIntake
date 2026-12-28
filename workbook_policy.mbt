///|
priv struct BoundSheetPolicy {
  template : Template
  conditions : Array[RowCondition]
  fixed : Array[FixedCell]
  options : SheetPolicy
  unique_columns : Map[Int32, Int32]
}

///|
/// Approved templates and options for all required sheets.
pub struct WorkbookPolicy {
  priv links : Array[Reference]
  priv sheets : Array[BoundSheetPolicy]
}

///|
pub(all) enum WorkbookExport {
  DiagnosticsOnly
  CellsBySheet
  RowsBySheet
}

///|
pub(all) enum WorkbookSheetData {
  SheetCells(String, Array[AcceptedCell])
  SheetRows(String, Array[AcceptedRow])
}

///|
pub(all) enum WorkbookSubmission {
  WorkbookAccepted(Array[WorkbookSheetData])
  WorkbookRejected(Array[Finding])
}

///|
/// Compile every explicitly selected sheet and check policy options before intake.
pub fn compile_workbook_policy(
  approved : BytesView,
  sheets : ArrayView[SheetPolicy],
) -> WorkbookPolicy raise {
  bind_workbook(approved, sheets, [], false)
}

///|
/// Compile a complete JSON policy, including fixed cells. Set require_rows
/// when the caller needs row-oriented output.
pub fn compile_policy(
  approved : BytesView,
  text : StringView,
  require_rows~ : Bool = false,
) -> WorkbookPolicy raise {
  let extras = []
  let sheets = parse_settings(text, Some(extras))
  bind_workbook(approved, sheets[:], extras, require_rows)
}

///|
fn bind_workbook(
  approved : BytesView,
  sheets : ArrayView[SheetPolicy],
  extras : Array[Map[String, Json]],
  require_rows : Bool,
) -> WorkbookPolicy raise {
  guard !sheets.is_empty() && sheets.length() <= 64 else {
    raise InvalidTemplate("Policy must specify 1 through 64 required sheets")
  }
  let book = read_intake_workbook(approved)
  let layout_cache : Map[String, SheetLayout] = Map([])
  let seen : Map[String, Unit] = Map([])
  let result : Array[BoundSheetPolicy] = []
  let mut remaining = 100_000
  for index, options in sheets {
    let extra = extras.get(index).unwrap_or(Map([]))
    let name = options.sheet
    guard !name.trim().is_empty() && !seen.contains(name.to_lower()) else {
      raise InvalidTemplate("Duplicate or empty required sheet: " + name)
    }
    seen[name.to_lower()] = ()
    guard !(options.reject_uncovered || !options.unique_by.is_empty()) ||
      options.header_row is Some(_) else {
      raise InvalidTemplate(
        "Sheet " +
        name +
        " requires header_row for unique_by or reject_uncovered",
      )
    }
    let bound = try {
      guard book.sheet(name) is Some(sheet) else {
        raise InvalidTemplate("Missing template sheet " + name)
      }
      let fixed = bind_fixed(
        sheet,
        cached_layout(book, sheet, layout_cache),
        extra.get("fixed"),
        remaining,
      )
      let template = compile_sheet_template(
        book,
        name,
        options.header_row,
        layout_cache,
        remaining - fixed.length(),
        allow_empty=!fixed.is_empty(),
        external=external_fields(extra.get("fields")),
      )
      guard template.sheet == name else {
        raise InvalidTemplate(
          "Use the exact approved sheet name " + template.sheet,
        )
      }
      if template.rules.is_empty() &&
        (options.skip_empty_rows || options.reject_uncovered) {
        raise InvalidTemplate("Row options require input rules")
      }
      if require_rows &&
        !template.rules.is_empty() &&
        options.header_row is None {
        raise InvalidTemplate(
          "Row export requires header_row for sheet " + name,
        )
      }
      let unique_columns = key_columns(template, None, options.unique_by[:])
      {
        template,
        fixed,
        conditions: bind_conditions(template, extra.get("conditions")),
        options: { ..options, unique_by: options.unique_by.copy(), },
        unique_columns,
      }
    } catch {
      InvalidTemplate(message) =>
        raise InvalidTemplate("Sheet " + name + ": " + message)
      error => raise error
    }
    remaining -= bound.template.rules.length() + bound.fixed.length()
    result.push(bound)
  }
  { sheets: result, links: bind_references(result, extras), }
}

///|
/// Describe required sheets and options in configured order.
pub fn describe_workbook_policy(policy : WorkbookPolicy) -> Json {
  Json::object({
    "version": Json::number(1),
    "sheets": Json::array(
      policy.sheets.map(bound => {
        let options = ToJson::to_json(bound.options)
        let links = policy.links.filter(l => l.source == bound.template.sheet)
        if options is Object(info) && !links.is_empty() {
          info["references"] = Json::array(links.map(l => l.describe()))
        }
        if options is Object(data) && !bound.conditions.is_empty() {
          data["conditions"] = Json::array(
            bound.conditions.map(c => c.describe()),
          )
        }
        if options is Object(fields) && !bound.fixed.is_empty() {
          fields["fixed"] = Json::array(
            bound.fixed.map(c => Json::string(c.address)),
          )
        }
        Json::object({
          "options": options,
          "template": ToJson::to_json(describe_template(bound.template)),
        })
      }),
    ),
  })
}

///|
/// Reject the entire workbook when any required sheet has findings.
pub fn inspect_workbook(
  policy : WorkbookPolicy,
  submission : BytesView,
  output~ : WorkbookExport = DiagnosticsOnly,
) -> WorkbookSubmission raise {
  if output is RowsBySheet {
    for bound in policy.sheets {
      guard bound.template.rules.is_empty() ||
        !bound.template.headers.is_empty() else {
        raise InvalidTemplate(
          "Row export requires header_row for sheet " + bound.template.sheet,
        )
      }
    }
  }
  let book = read_intake_workbook(submission)
  let findings : Array[Finding] = []
  let records : Map[String, Array[AcceptedRow]] = Map([])
  for link in policy.links {
    records[link.sheet] = []
    records[link.source] = []
  }
  let exports : Array[WorkbookSheetData] = []
  for bound in policy.sheets {
    let cells : Array[AcceptedCell] = []
    let need_rows = records.contains(bound.template.sheet) ||
      output is RowsBySheet ||
      !bound.conditions.is_empty()
    let accepted = if !need_rows && output is DiagnosticsOnly {
      None
    } else {
      Some(cells)
    }
    let issues = evaluate_sheet(
      bound.template,
      book,
      bound.unique_columns,
      skip_empty_rows=bound.options.skip_empty_rows,
      reject_uncovered=bound.options.reject_uncovered,
      fixed=bound.fixed,
      accepted?,
    )
    findings.append(issues)
    if issues.is_empty() {
      let rows = if need_rows {
        group_accepted_rows(bound.template, cells)
      } else {
        []
      }
      check_conditions(bound, rows, findings)
      let name = bound.template.sheet
      if records.contains(name) {
        records[name] = rows
      }
      match output {
        DiagnosticsOnly => ()
        CellsBySheet => exports.push(SheetCells(name, cells))
        RowsBySheet => exports.push(SheetRows(name, rows))
      }
    }
  }
  if findings.is_empty() {
    check_references(policy.links, records, findings)
  }
  if findings.is_empty() {
    WorkbookAccepted(exports)
  } else {
    WorkbookRejected(findings)
  }
}
