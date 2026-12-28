///|
fn policy_numbers(version : String, row : String) -> String {
  "{\"version\":" +
  version +
  ",\"sheets\":[{\"sheet\":\"Quote\",\"header_row\":" +
  row +
  "}]}"
}

///|
fn expect_invalid_policy(text : String, field : String) -> Unit raise {
  let rejected = try {
    ignore(@moonsheetintake.parse_policy(text[:]))
    false
  } catch {
    @moonsheetintake.InvalidTemplate(message) => message.contains(field)
    _ => false
  }
  assert_true(rejected, msg="Expected a diagnostic for " + field)
}

///|
test "policy integer fields reject fractional digits lost to binary64 rounding" {
  for
    token in [
      "1.00000000000000001", "0.99999999999999999", "100000000000000001e-17", "1.00000000000000001e0",
      "1.5", "0", "-0", "-1", "1e2147483647", "1e-2147483648", "1e99999999999999999",
      "1e-99999999999999999", "null", "\"1\"",
    ] {
    expect_invalid_policy(policy_numbers(token, "1"), "version")
    expect_invalid_policy(policy_numbers("1", token), "sheets[0].header_row")
  }
  for
    token in [
      "1048576.00000000001", "1048575.99999999999", "1048577", "10485761e-1",
    ] {
    expect_invalid_policy(policy_numbers("1", token), "sheets[0].header_row")
  }
}

///|
test "policies accept exact decimal and exponent representations after rejection" {
  for
    one in [
      "1", "1.0", "0.01e+02", "10e-1", "1.000E-0", "100000000000000000000e-20", "1e+0000000000000000",
    ] {
    let text = policy_numbers(one, one)
    let sheets = @moonsheetintake.parse_policy(text[:])
    assert_eq(sheets[0].header_row, Some(1))
  }
  for last in ["1048576", "1048576.000", "1.048576e6", "104857600E-2"] {
    let text = policy_numbers("1", last)
    let sheets = @moonsheetintake.parse_policy(text[:])
    assert_eq(sheets[0].header_row, Some(1048576))
  }
}

///|
test "policy API measures its 64 KiB limit in UTF-8 bytes" {
  let base = "{\"version\":1,\"sheets\":[{\"sheet\":\"表\"}]}"
  let full = base + " ".repeat(65536 - base.length() - 2)
  assert_eq(@moonsheetintake.parse_policy(full[:])[0].sheet, "表")
  expect_invalid_policy(full + " ", "64 KiB")
}
