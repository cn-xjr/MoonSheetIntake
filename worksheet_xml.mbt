///|
// mbtexcel 0.4.0 loses some facts while it builds its worksheet model. Dates
// and unknown cell types turn into text, the row number around a cell is never
// compared with the cell address, numbers are parsed before their character
// references are decoded, and 1_0 is read as 10. This pass reads the stored XML
// first and rewrites only the affected spans, so validation sees what the file
// really contains.
//
// CellValue has no date or unknown type. Both travel as an error cell whose
// text starts with one of these marks. Real error cells are marked as well, so
// no submitted text can pass for another kind.
const DATE_MARK = "date:"

///|
const ERROR_MARK = "error:"

///|
const UNKNOWN_MARK = "unknown:"

///|
const ROW_MARK = "row:"

///|
const VALUE_MARK = "value:"

///|
let spreadsheet_namespaces : Array[String] = [
  "http://schemas.openxmlformats.org/spreadsheetml/2006/main", "http://purl.oclc.org/ooxml/spreadsheetml/main",
]

///|
let relationship_namespaces : Array[String] = [
  "http://schemas.openxmlformats.org/officeDocument/2006/relationships", "http://purl.oclc.org/ooxml/officeDocument/relationships",
]

///|
priv struct XmlEdit {
  start : Int32
  end : Int32
  text : String
}

///|
fn apply_edits(xml : String, edits : Array[XmlEdit]) -> String {
  edits.sort_by((a, b) => a.start.compare(b.start))
  let out = StringBuilder()
  let mut begin = 0
  for edit in edits {
    out.write_view(xml[begin:edit.start])
    out.write_string(edit.text)
    begin = edit.end
  }
  out.write_view(xml[begin:])
  out.to_string()
}

///|
// Attribute values can contain '>'.
fn open_tag_end(xml : String, from : Int32) -> Int32 {
  let mut quote = 0
  for i in from..<xml.length() {
    let unit = xml[i].to_int()
    if quote != 0 {
      if unit == quote {
        quote = 0
      }
    } else if unit == 34 || unit == 39 {
      quote = unit
    } else if unit == 62 {
      return i
    }
  }
  xml.length()
}

///|
// Read character data up to the closing tag. References are decoded once and
// CDATA is literal. A value cannot contain child elements.
fn character_data(xml : String, start : Int32) -> (Int32, String)? raise {
  // Nearly all values are one plain run of text.
  if xml[start:].find("<") is Some(length) &&
    xml[start + length:].has_prefix("</") &&
    !xml[start:start + length].contains("&") {
    return Some((start + length, xml[start:start + length].to_owned()))
  }
  let out = StringBuilder()
  let mut at = start
  while xml[at:].find("<") is Some(length) {
    out.write_string(@ooxml.decode_xml_attribute(xml[at:at + length]))
    at += length
    let rest = xml[at:]
    if rest.has_prefix("</") {
      return Some((at, out.to_string()))
    }
    let close = if rest.has_prefix("<![CDATA[") {
      "]]>"
    } else if rest.has_prefix("<!--") {
      "-->"
    } else if rest.has_prefix("<?") {
      "?>"
    } else {
      return None
    }
    guard rest.find(close) is Some(end) else { return None }
    if close == "]]>" {
      out.write_view(rest[9:end])
    }
    at += end + close.length()
  }
  None
}

///|
// Return a decoded attribute and replace a spelling that uses references.
fn plain_attribute(
  scanner : @ooxml.XmlStartTagScanner,
  name : String,
  edits : Array[XmlEdit],
) -> String? raise {
  guard scanner.attribute_view("", name) is Some(raw) else { return None }
  let value = @ooxml.decode_xml_attribute(raw)
  if raw != value {
    let start = raw.start_offset()
    let text = @ooxml.escape_xml_attr(value)
    edits.push({ start, end: start + raw.length(), text, })
  }
  Some(value)
}

///|
// A worksheet that cannot be trusted is replaced by one marked cell. The error
// is raised after reading, when the sheet name is known.
fn broken_worksheet(
  dialect : String,
  position : (Int32, Int32),
  mark : String,
) -> String raise {
  let cell = @xlsx.coordinates_to_cell_name(position.0, position.1)
  "<worksheet xmlns=\"" +
  dialect +
  "\"><sheetData><row><c r=\"" +
  cell +
  "\" t=\"e\"><v>" +
  mark +
  "</v></c></row></sheetData></worksheet>"
}

///|
// Return the rewritten part, or None when the reader can take it unchanged.
fn normalize_worksheet(source : String) -> String? raise {
  let root = @ooxml.XmlStartTagScanner::new(source)
  guard root.next() && root.local_name() == "worksheet" else { return None }
  let dialect = root.namespace_uri().to_owned()
  // Use the same markup compatibility view as the reader.
  let xml = @ooxml.project_xml_markup_compatibility(
    source,
    spreadsheet_namespaces + relationship_namespaces,
    extension_elements=spreadsheet_namespaces.map(uri => (uri, "ext")),
  )
  let scanner = @ooxml.XmlStartTagScanner::new(xml)
  let edits : Array[XmlEdit] = []
  let has_references = xml.contains("&#")
  // The last element seen at each depth is an ancestor of the current one.
  let mut in_data = false
  let mut in_row = false
  let mut in_cell = false
  let mut row : Int32? = None
  let mut column = 0
  let mut kind = "n"
  let mut kind_start = 0
  let mut kind_end = 0
  while scanner.next() {
    let name = scanner.local_name()
    let own = scanner.namespace_uri() == dialect
    match scanner.depth() {
      2 => {
        in_data = own && name == "sheetData"
        in_row = false
        in_cell = false
      }
      3 => {
        in_row = in_data && own && name == "row"
        in_cell = false
        row = None
        guard in_row else { continue }
        if has_references {
          ignore(plain_attribute(scanner, "s", edits))
        }
        if plain_attribute(scanner, "r", edits) is Some(text) {
          let number = @string.parse_int(text, radix=10) catch {
            _ => raise InvalidTemplate("Invalid worksheet row number " + text)
          }
          row = Some(number)
        }
      }
      4 => {
        in_cell = in_row && own && name == "c"
        guard in_cell else { continue }
        if has_references {
          ignore(plain_attribute(scanner, "s", edits))
        }
        if plain_attribute(scanner, "r", edits) is Some(cell) {
          let position = bounds(cell)
          column = position.0
          if row is Some(outer) && outer != position.1 {
            let mark = ROW_MARK + outer.to_string()
            return Some(broken_worksheet(dialect, position, mark))
          }
          // Without a row number, all cells of the row must still agree.
          row = Some(position.1)
        }
        kind = "n"
        guard scanner.attribute_view("", "t") is Some(raw) else { continue }
        kind = @ooxml.decode_xml_attribute(raw)
        kind_start = raw.start_offset()
        kind_end = kind_start + raw.length()
        match kind {
          // A date cell without a value stays blank.
          "d" => ()
          "n" | "s" | "b" | "e" | "str" | "inlineStr" =>
            if raw != kind {
              edits.push({ start: kind_start, end: kind_end, text: kind, })
            }
          // An unknown type is unsupported even if the cell stores no value.
          _ => edits.push({ start: kind_start, end: kind_end, text: "e", })
        }
      }
      5 => {
        guard in_cell && own && name == "v" else { continue }
        let start = open_tag_end(xml, name.start_offset() + name.length()) + 1
        if xml[start - 2] == '/' {
          continue
        }
        guard character_data(xml, start) is Some((end, value)) &&
          !((kind == "n" || kind == "s") && value.contains("_")) else {
          let position = (column, row.unwrap_or(0))
          return Some(broken_worksheet(dialect, position, VALUE_MARK))
        }
        if value.is_empty() {
          continue
        }
        match kind {
          "str" | "inlineStr" => ()
          "n" | "s" | "b" =>
            if xml[start:end].contains("&") {
              let text = @ooxml.escape_xml_text(value)
              edits.push({ start, end, text, })
            }
          "e" => edits.push({ start, end: start, text: ERROR_MARK, })
          "d" => {
            edits.push({ start: kind_start, end: kind_end, text: "e", })
            edits.push({ start, end: start, text: DATE_MARK, })
          }
          _ => edits.push({ start, end: start, text: UNKNOWN_MARK, })
        }
      }
      _ => ()
    }
  }
  if edits.is_empty() {
    None
  } else {
    Some(apply_edits(xml, edits))
  }
}

///|
priv enum PartEncoding {
  Utf8
  Utf16(@utf16.Endian)
  // Every byte maps to one character. This keeps the markup of legacy single
  // byte encodings readable and writes other text back byte for byte.
  SingleByte
}

///|
fn decode_part(bytes : BytesView) -> (String, PartEncoding)? {
  let endian : @utf16.Endian? = match bytes {
    [0xff, 0xfe, ..] => Some(Little)
    [0xfe, 0xff, ..] => Some(Big)
    // An XML part starts with '<', white space or a UTF-8 byte order mark.
    [0xef | 0x3c | 0x20 | 0x09 | 0x0a | 0x0d, ..] => None
    _ => return None
  }
  if endian is Some(endianness) {
    let text = @utf16.decode(bytes[2:], endianness~) catch { _ => return None }
    return Some((text, Utf16(endianness)))
  }
  let text = @utf8.decode(bytes, ignore_bom=true) catch {
    _ => {
      let text = StringBuilder()
      for byte in bytes {
        text.write_char(byte.to_char())
      }
      return Some((text.to_string(), SingleByte))
    }
  }
  Some((text, Utf8))
}

///|
fn encode_part(text : String, encoding : PartEncoding) -> Bytes {
  match encoding {
    Utf8 => @utf8.encode(text)
    Utf16(endianness) => @utf16.encode(text, bom=true, endianness~)
    SingleByte => Bytes::makei(text.length(), i => text[i].to_byte())
  }
}

///|
// Every part with a worksheet root is checked. The reader accepts no other
// part as a worksheet, so package relationships need not be resolved here.
fn normalize_archive(archive : @zip.Archive) -> Unit raise {
  let changed : Array[(String, Bytes)] = []
  for entry in archive.entries() {
    guard decode_part(entry.data()) is Some((source, encoding)) else {
      continue
    }
    let text = normalize_worksheet(source) catch {
      // The reader runs the same scanner over the same text and reports it.
      @ooxml.ParseXmlError::InvalidXml(..) => None
      error => raise error
    }
    if text is Some(xml) {
      changed.push((entry.name(), encode_part(xml, encoding)))
    }
  }
  for part in changed {
    guard archive.replace(part.0, part.1[:]) else {
      raise InvalidTemplate("Cannot check worksheet part " + part.0)
    }
  }
}
