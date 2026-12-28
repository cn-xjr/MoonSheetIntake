///|
#derive(Eq)
priv enum NumericRule {
  AnyFinite
  InRange(Double, Double)
  OutsideRange(Double, Double)
  Exactly(Double)
  Different(Double)
  Above(Double)
  AtLeast(Double)
  Below(Double)
  AtMost(Double)
}

///|
fn numeric_operand(
  text : String,
  name : String,
  whole : Bool,
  location : String,
  nonnegative : Bool,
) -> Double raise IntakeError {
  let message = "Expected a literal " +
    (if whole { "32-bit integer" } else { "finite number" }) +
    " for " +
    name +
    " at " +
    location
  guard text
    .iter()
    .all(c => {
      ('0' <= c && c <= '9') ||
      c == '+' ||
      c == '-' ||
      (!whole && (c == '.' || c == 'e' || c == 'E'))
    }) else {
    raise InvalidTemplate(message)
  }
  let value = if whole {
    (@string.parse_int(text) catch { _ => raise InvalidTemplate(message) }).to_double()
  } else {
    @string.parse_double(text) catch {
      _ => raise InvalidTemplate(message)
    }
  }
  guard !value.is_nan() && !value.is_inf() else {
    raise InvalidTemplate(message)
  }
  guard !nonnegative || value >= 0.0 else {
    raise InvalidTemplate(
      "Text length threshold must be nonnegative at " + location,
    )
  }
  value
}

///|
fn compile_numeric_rule(
  rule : @xlsx.DataValidation,
  whole : Bool,
) -> NumericRule raise IntakeError {
  let nonnegative = rule.validation_type == "textLength"
  let first = numeric_operand(
    rule.formula1,
    "the first operand",
    whole,
    rule.sqref,
    nonnegative,
  )
  match rule.operator {
    "" | "between" | "notBetween" => {
      let last = numeric_operand(
        rule.formula2,
        "the second operand",
        whole,
        rule.sqref,
        nonnegative,
      )
      guard first <= last else {
        raise InvalidTemplate("Reversed bounds at " + rule.sqref)
      }
      if rule.operator == "notBetween" {
        OutsideRange(first, last)
      } else {
        InRange(first, last)
      }
    }
    op => {
      guard rule.formula2.is_empty() else {
        raise InvalidTemplate(
          "Unexpected second numeric operand at " + rule.sqref,
        )
      }
      match op {
        "equal" => Exactly(first)
        "notEqual" => Different(first)
        "greaterThan" => Above(first)
        "greaterThanOrEqual" => AtLeast(first)
        "lessThan" => Below(first)
        "lessThanOrEqual" => AtMost(first)
        _ =>
          raise InvalidTemplate(
            "Unsupported numeric operator at " + rule.sqref + ": " + op,
          )
      }
    }
  }
}

///|
fn NumericRule::accepts(self : NumericRule, value : Double) -> Bool {
  match self {
    AnyFinite => true
    InRange(first, last) => first <= value && value <= last
    OutsideRange(first, last) => value < first || value > last
    Exactly(limit) => value == limit
    Different(limit) => value != limit
    Above(limit) => value > limit
    AtLeast(limit) => value >= limit
    Below(limit) => value < limit
    AtMost(limit) => value <= limit
  }
}

///|
fn NumericRule::describe(
  self : NumericRule,
  kind : String,
  whole : Bool,
) -> String {
  let show = (value : Double) => {
    if whole {
      value.to_int().to_string()
    } else {
      value.to_string()
    }
  }
  let comparison = match self {
    AnyFinite => "of any permitted size"
    InRange(first, last) => "from \{show(first)} through \{show(last)}"
    OutsideRange(first, last) => "outside \{show(first)} through \{show(last)}"
    Exactly(limit) => "equal to \{show(limit)}"
    Different(limit) => "different from \{show(limit)}"
    Above(limit) => "greater than \{show(limit)}"
    AtLeast(limit) => "at least \{show(limit)}"
    Below(limit) => "less than \{show(limit)}"
    AtMost(limit) => "at most \{show(limit)}"
  }
  kind + " " + comparison
}
