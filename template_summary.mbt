///|
priv struct RuleRegion {
  range : String
  area : CellArea
  allow_blank : Bool
  constraint : Constraint
}

///|
/// Approved header binding in the selected worksheet.
#derive(ToJson)
pub(all) struct HeaderSummary {
  cell : String
  label : String
}

///|
/// One rectangular area sharing one effective rule.
/// Operands contain dropdown text or numeric thresholds in operator order.
#derive(ToJson)
pub(all) struct RuleSummary {
  range : String
  allow_blank : Bool
  kind : String
  operator : String
  operands : Array[Json]
}

///|
/// Reviewable view of an approved worksheet policy.
#derive(ToJson)
pub(all) struct TemplateSummary {
  sheet : String
  covered_cells : Int32
  headers : Array[HeaderSummary]
  rules : Array[RuleSummary]
}

///|
fn NumericRule::operands(self : NumericRule) -> (String, Array[Json]) {
  let (op, values) = match self {
    AnyFinite => ("any", [])
    InRange(lo, hi) => ("between", [lo, hi])
    OutsideRange(lo, hi) => ("notBetween", [lo, hi])
    Exactly(limit) => ("equal", [limit])
    Different(limit) => ("notEqual", [limit])
    Above(limit) => ("greaterThan", [limit])
    AtLeast(limit) => ("greaterThanOrEqual", [limit])
    Below(limit) => ("lessThan", [limit])
    AtMost(limit) => ("lessThanOrEqual", [limit])
  }
  (op, values.map(value => Json::number(value)))
}

///|
fn RuleRegion::summarize(self : RuleRegion) -> RuleSummary {
  let (kind, operator, operands) = match self.constraint {
    Options(options, _) => ("list", "oneOf", options.map(Json::string))
    Number(whole, rule) => {
      let (op, operands) = rule.operands()
      (if whole { "whole" } else { "decimal" }, op, operands)
    }
    TextLength(rule) => {
      let (op, operands) = rule.operands()
      ("textLength", op, operands)
    }
  }
  {
    range: self.range,
    allow_blank: self.allow_blank,
    kind,
    operator,
    operands,
  }
}

///|
/// Describe the effective policy without reading any returned workbook.
/// Rule areas are sorted by starting row and column. Headers are in column order.
pub fn describe_template(template : Template) -> TemplateSummary {
  {
    sheet: template.sheet,
    covered_cells: template.rules.length(),
    headers: template.headers.map(item => { cell: item.0, label: item.1, }),
    rules: template.regions.map(region => region.summarize()),
  }
}
