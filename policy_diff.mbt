///|
/// A local change to a compiled policy. An empty cell denotes a sheet or workbook option.
#derive(ToJson)
pub(all) struct WorkbookChange {
  sheet : String
  cell : String
  code : String
  impact : String
}

///|
fn direction(narrower : Bool, wider : Bool) -> String {
  match (narrower, wider) {
    (true, false) => "tightened"
    (false, true) => "loosened"
    _ => "review"
  }
}

///|
fn closed_interval(rule : NumericRule) -> (Double?, Double?)? {
  match rule {
    AnyFinite => Some((None, None))
    AtLeast(lo) => Some((Some(lo), None))
    AtMost(hi) => Some((None, Some(hi)))
    InRange(lo, hi) => Some((Some(lo), Some(hi)))
    Exactly(n) => Some((Some(n), Some(n)))
    _ => None
  }
}

///|
fn inside(inner : (Double?, Double?), outer : (Double?, Double?)) -> Bool {
  let lower = match (inner.0, outer.0) {
    (_, None) => true
    (Some(a), Some(b)) => a >= b
    _ => false
  }
  guard lower else { return false }
  match (inner.1, outer.1) {
    (_, None) => true
    (Some(a), Some(b)) => a <= b
    _ => false
  }
}

///|
fn constraint_impact(old : Constraint, next : Constraint) -> String {
  match (old, next) {
    (Options(a), Options(b)) => {
      let x = option_set(a)
      let y = option_set(b)
      direction(
        y.keys().all(k => x.contains(k)),
        x.keys().all(k => y.contains(k)),
      )
    }
    (Number(x, _), Number(y, _)) if x != y => "incompatible"
    (Number(_, a), Number(_, b)) | (TextLength(a), TextLength(b)) => {
      guard closed_interval(a) is Some(x) && closed_interval(b) is Some(y) else {
        return "review"
      }
      direction(inside(y, x), inside(x, y))
    }
    _ => "incompatible"
  }
}

///|
fn Reference::signature(self : Reference) -> String {
  let pairs = []
  for i, label in self.fields {
    pairs.push(ToJson::to_json((label, self.target[i])).stringify())
  }
  pairs.sort()
  ToJson::to_json((self.sheet, pairs)).stringify()
}

///|
fn semantics(
  bound : BoundSheetPolicy,
  policy : WorkbookPolicy,
  links : Bool,
) -> Map[String, Unit] {
  if links {
    option_set(
      policy.links
      .filter(l => l.source == bound.template.sheet)
      .map(l => l.signature()),
    )
  } else {
    option_set(bound.conditions.map(c => c.describe().stringify()))
  }
}

///|
fn compare_bound(
  old : BoundSheetPolicy,
  next : BoundSheetPolicy,
  previous : WorkbookPolicy,
  candidate : WorkbookPolicy,
  changes : Array[WorkbookChange],
) -> Unit {
  let sheet = old.template.sheet
  let add = (cell, code, impact) => changes.push({ sheet, cell, code, impact, })
  let a = old.options
  let b = next.options
  if a.header_row != b.header_row {
    add("", "header_row_changed", "incompatible")
  }
  if a.skip_empty_rows != b.skip_empty_rows {
    add("", "skip_empty_rows_changed", "review")
  }
  if a.reject_uncovered != b.reject_uncovered {
    add(
      "",
      "reject_uncovered_changed",
      direction(b.reject_uncovered, a.reject_uncovered),
    )
  }
  let first = a.unique_by.copy()
  let second = b.unique_by.copy()
  first.sort()
  second.sort()
  if first != second {
    add("", "unique_by_changed", direction(first.is_empty(), second.is_empty()))
  }
  for links in [false, true] {
    let x = semantics(old, previous, links)
    let y = semantics(next, candidate, links)
    let added = y.keys().any(k => !x.contains(k))
    let removed = x.keys().any(k => !y.contains(k))
    if added || removed {
      add(
        "",
        if links {
          "references_changed"
        } else {
          "conditions_changed"
        },
        direction(added, removed),
      )
    }
  }
  let fixed = Map([])
  for item in next.fixed {
    fixed[item.address] = item.value
  }
  for item in old.fixed {
    match fixed.get(item.address) {
      None => add(item.address, "fixed_removed", "loosened")
      Some(value) => {
        if value != item.value {
          add(item.address, "fixed_changed", "incompatible")
        }
        fixed.remove(item.address)
      }
    }
  }
  for cell, _ in fixed {
    add(cell, "fixed_added", "tightened")
  }
  let left = Map([])
  let right = Map([])
  for rule in old.template.rules {
    left[rule.reference] = rule
  }
  for rule in next.template.rules {
    right[rule.reference] = rule
  }
  let cache : Map[(Int32, Int32), String] = Map([])
  for change in compare_templates(old.template, next.template).changes {
    let cell = change.cell
    let impact = match change.code {
      "blank_policy_changed" =>
        direction(!right[cell].allow_blank, right[cell].allow_blank)
      "constraint_changed" => {
        let x = left[cell]
        let y = right[cell]
        let key = (x.definition_id, y.definition_id)
        if !cache.contains(key) {
          cache[key] = constraint_impact(x.constraint, y.constraint)
        }
        cache[key]
      }
      _ => "incompatible"
    }
    add(cell, change.code, impact)
  }
}

///|
// Keep lexical ordering independent of the backend's default string order.
fn lexical(a : String, b : String) -> Int32 {
  for i in 0..<a.length().min(b.length()) {
    if a[i] != b[i] {
      return a[i].compare(b[i])
    }
  }
  a.length().compare(b.length())
}

///|
/// Compare effective workbook rules and settings without exposing fixed data.
pub fn compare_workbook_policies(
  previous : WorkbookPolicy,
  candidate : WorkbookPolicy,
) -> Array[WorkbookChange] {
  let changes = []
  let remaining = Map([])
  for bound in candidate.sheets {
    remaining[bound.template.sheet] = bound
  }
  for old in previous.sheets {
    let sheet = old.template.sheet
    match remaining.get(sheet) {
      Some(next) => {
        compare_bound(old, next, previous, candidate, changes)
        remaining.remove(sheet)
      }
      None =>
        changes.push({
          sheet,
          cell: "",
          code: "sheet_removed",
          impact: "incompatible",
        })
    }
  }
  for sheet, _ in remaining {
    changes.push({
      sheet,
      cell: "",
      code: "sheet_added",
      impact: "incompatible",
    })
  }
  if remaining.is_empty() &&
    previous.sheets.length() == candidate.sheets.length() &&
    previous.sheets.map(b => b.template.sheet) !=
    candidate.sheets.map(b => b.template.sheet) {
    changes.push({
      sheet: "",
      cell: "",
      code: "sheet_order_changed",
      impact: "incompatible",
    })
  }
  changes.sort_by((a, b) => {
    if a.sheet != b.sheet {
      lexical(a.sheet, b.sheet)
    } else if a.cell != b.cell {
      lexical(a.cell, b.cell)
    } else {
      lexical(a.code, b.code)
    }
  })
  changes
}
