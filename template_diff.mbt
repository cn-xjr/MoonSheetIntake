///|
/// A change at an A1 address. Sheet-level changes have an empty address.
#derive(ToJson)
pub(all) struct PolicyChange {
  cell : String
  code : String
}

///|
/// Differences between two compiled policies.
#derive(ToJson)
pub(all) struct TemplateDiff {
  previous_sheet : String
  candidate_sheet : String
  changes : Array[PolicyChange]
}

///|
fn option_set(options : Array[String]) -> Map[String, Unit] {
  let result : Map[String, Unit] = Map([])
  for option in options {
    result[option] = ()
  }
  result
}

///|
// A typed-in list also accepts the stored form of a numeric or logical option.
fn Constraint::allows_options(self : Constraint, other : Constraint) -> Bool {
  guard self is Options(outer, outer_stored) &&
    other is Options(inner, inner_stored) else {
    return false
  }
  let allowed = option_set(outer)
  inner.all(option => allowed.contains(option)) &&
  (inner_stored.is_empty() || !outer_stored.is_empty())
}

///|
fn Constraint::same_policy(self : Constraint, other : Constraint) -> Bool {
  match (self, other) {
    (Options(_, _), Options(_, _)) =>
      self.allows_options(other) && other.allows_options(self)
    (Number(a_whole, a), Number(b_whole, b)) => a_whole == b_whole && a == b
    (TextLength(a), TextLength(b)) => a == b
    _ => false
  }
}

///|
fn compare_headers(
  previous : Template,
  candidate : Template,
  changes : Array[PolicyChange],
) -> Unit {
  let remaining = Map::from_array(candidate.headers)
  for (cell, label) in previous.headers {
    match remaining.get(cell) {
      None => changes.push({ cell, code: "header_removed", })
      Some(new_label) => {
        remaining.remove(cell)
        if label != new_label {
          changes.push({ cell, code: "header_changed", })
        }
      }
    }
  }
  for cell, _ in remaining {
    changes.push({ cell, code: "header_added", })
  }
}

///|
/// Compare effective cell coverage, rule kind and operands, blank policy, and
/// bound headers. Rule block splitting and dropdown list order do not affect it.
pub fn compare_templates(
  previous : Template,
  candidate : Template,
) -> TemplateDiff {
  let changes : Array[PolicyChange] = []
  if previous.sheet != candidate.sheet {
    changes.push({ cell: "", code: "sheet_changed", })
  }
  compare_headers(previous, candidate, changes)
  let remaining : Map[String, Rule] = Map([])
  for rule in candidate.rules {
    remaining[rule.reference] = rule
  }
  // A single validation definition can govern thousands of cells.
  let same_constraints : Map[(Int32, Int32), Bool] = Map([])
  for old in previous.rules {
    let cell = old.reference
    match remaining.get(cell) {
      None => changes.push({ cell, code: "rule_removed", })
      Some(updated) => {
        remaining.remove(cell)
        if old.allow_blank != updated.allow_blank {
          changes.push({ cell, code: "blank_policy_changed", })
        }
        let key = (old.definition_id, updated.definition_id)
        let same = match same_constraints.get(key) {
          Some(value) => value
          None => {
            let value = old.constraint.same_policy(updated.constraint)
            same_constraints[key] = value
            value
          }
        }
        if !same {
          changes.push({ cell, code: "constraint_changed", })
        }
      }
    }
  }
  for cell, _ in remaining {
    changes.push({ cell, code: "rule_added", })
  }
  changes.sort_by((a, b) => {
    let cell_order = a.cell.compare(b.cell)
    if cell_order == 0 {
      a.code.compare(b.code)
    } else {
      cell_order
    }
  })
  { previous_sheet: previous.sheet, candidate_sheet: candidate.sheet, changes, }
}
