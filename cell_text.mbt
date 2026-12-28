///|
// mbtexcel 0.4.0 resolves shared strings and XML entities but leaves Excel's
// ST_Xstring escapes intact. Only cell text crosses this boundary. Formula
// syntax, sheet references and user-supplied policy labels stay untouched.
fn read_input_cell(
  sheet : @xlsx.Worksheet,
  address : String,
) -> @xlsx.CellValue? raise {
  match sheet.get_cell_value_raw(address) {
    Some(String(text)) => Some(String(decode_cell_text(text)))
    other => other
  }
}

///|
fn xstring_unit(text : String, start : Int32) -> Int32? {
  guard start + 7 <= text.length() &&
    text[start] == '_' &&
    text[start + 1] == 'x' &&
    text[start + 6] == '_' else {
    return None
  }
  let mut value = 0
  for i in (start + 2)..<(start + 6) {
    let unit = text[i].to_int()
    let digit = match unit {
      48..<=57 => unit - 48
      65..<=70 => unit - 65 + 10
      97..<=102 => unit - 97 + 10
      _ => return None
    }
    value = value * 16 + digit
  }
  Some(value)
}

///|
// Decode only XML-forbidden characters, CR, and the protective underscore
// in _x005F_xHHHH_. Never rescan the decoded result or reinterpret arbitrary
// printable identifiers such as _x0041_ as characters.
fn decode_cell_text(text : String) -> String {
  guard text.find("_x") is Some(first) else { return text }
  let out = StringBuilder()
  let mut begin = 0
  let mut i = first
  while i + 7 <= text.length() {
    if xstring_unit(text, i) is Some(code) &&
      (
        (code < 32 && code != 9 && code != 10) ||
        code == 0xfffe ||
        code == 0xffff ||
        (code == 95 && xstring_unit(text, i + 6) is Some(_))
      ) {
      out.write_view(text[begin:i])
      out.write_char(code.to_char().unwrap())
      begin = i + 7
      // The protected token's closing underscore belongs to the literal.
      // It cannot also start a second escape.
      i = if code == 95 { begin + 6 } else { begin }
    } else {
      i += 1
    }
  }
  if begin == 0 {
    return text
  }
  out.write_view(text[begin:])
  out.to_string()
}
