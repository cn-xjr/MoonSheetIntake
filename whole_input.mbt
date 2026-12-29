///|
// Compute the decimal shift from the fractional places, exponent and
// trailing zeroes. Keep at most ten significant digits, even on huge input.
fn exact_decimal_i32(token : String) -> Int32? {
  let mut digits = ""
  let mut zeros = 0
  let mut fraction = 0
  let mut point = false
  let mut saw_digit = false
  let mut exponent = 0
  let mut exponent_sign = 1
  let mut exponent_at = -1
  let mut saw_exponent_digit = false
  let limit = token.length() + 10
  for i in 0..<token.length() {
    let ch = token[i].to_int()
    if ch == 43 || ch == 45 {
      if i == 0 {
        continue
      }
      guard exponent_at >= 0 && i == exponent_at + 1 else { return None }
      if ch == 45 {
        exponent_sign = -1
      }
    } else if ch == 46 && !point && exponent_at < 0 {
      point = true
    } else if (ch == 69 || ch == 101) && saw_digit && exponent_at < 0 {
      exponent_at = i
    } else if ch >= 48 && ch <= 57 {
      if exponent_at >= 0 {
        saw_exponent_digit = true
        // A larger exponent cannot be offset by any mantissa in this token.
        if exponent < limit {
          exponent = (exponent * 10 + ch - 48).min(limit)
        }
      } else {
        saw_digit = true
        if point {
          fraction += 1
        }
        if ch == 48 {
          if !digits.is_empty() {
            zeros += 1
          }
        } else {
          guard digits.length() + zeros < 10 else { return None }
          digits = digits + "0".repeat(zeros) + (ch - 48).to_string()
          zeros = 0
        }
      }
    } else {
      return None
    }
  }
  guard saw_digit && (exponent_at < 0 || saw_exponent_digit) else {
    return None
  }
  if digits.is_empty() {
    return Some(0)
  }
  let shift = exponent_sign * exponent - fraction + zeros
  guard shift >= 0 && digits.length() + shift <= 10 else { return None }
  let sign = if token.has_prefix("-") { "-" } else { "" }
  Some(
    @string.parse_int(sign + digits + "0".repeat(shift), radix=10) catch {
      _ => return None
    },
  )
}

///|
fn Rule::check_cell(
  self : Rule,
  sheet : @xlsx.Worksheet,
  date_shift : Double,
) -> Result[AcceptedValue, String] raise {
  let value = read_input_cell(sheet, self.reference)
  if self.constraint is Number(true, _) && value is Some(Numeric(_)) {
    guard sheet.get_cell(self.reference) is Some(raw) &&
      exact_decimal_i32(raw) is Some(n) else {
      return Err("invalid_value")
    }
    return self.check(Some(Numeric(n.to_double())), date_shift)
  }
  self.check(value, date_shift)
}
