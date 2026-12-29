///|
/// Maximum supported XLSX package size in bytes.
pub const MAX_WORKBOOK_BYTES = 16_000_000

///|
fn read_checked_package(
  bytes : BytesView,
  limits : @xlsx.ReadLimits,
) -> @xlsx.Workbook raise {
  let archive = @zip.read_all(
    bytes,
    limits=@zip.ReadLimits(
      max_package_bytes=limits.max_package_bytes(),
      max_entries=limits.max_archive_entries(),
      max_entry_uncompressed_bytes=limits.max_entry_uncompressed_bytes(),
      max_total_uncompressed_bytes=limits.max_total_uncompressed_bytes(),
    ),
  ) catch {
    _ => {
      // Let the reader name the problem, such as an encrypted package.
      ignore(@xlsx.read(bytes, limits~))
      raise InvalidTemplate("Cannot open the XLSX package")
    }
  }
  normalize_archive(archive)
  @xlsx.read_bounded_archive(archive, limits~)
}

///|
// Report a problem that normalize_part found in the stored XML.
fn check_stored_cell(sheet : @xlsx.Worksheet, cell : @xlsx.Cell) -> Unit raise {
  let row = cell.value.strip_prefix(ROW_MARK)
  guard row is Some(_) || cell.value == VALUE_MARK else { return }
  // Ordinary text can contain the same characters.
  guard sheet.get_cell_value_raw(cell.reference) is Some(Error(_)) else {
    return
  }
  let place = "Cell " + sheet.name + "!" + cell.reference
  if row is Some(number) {
    raise InvalidTemplate(
      place +
      " is stored in row " +
      number.to_owned() +
      ". Its address must match the row number. Save the workbook again.",
    )
  }
  raise InvalidTemplate(
    place + " has a malformed stored value. Save the workbook again.",
  )
}

///|
// The reader's own messages carry only a type name.
fn reader_problem(error : Error) -> String? {
  match error {
    @xlsx.InvalidXml(msg~) => Some("invalid XML, " + msg)
    @xlsx.MissingPart(path~) => Some("missing part " + path)
    @xlsx.InvalidSharedString(index~) =>
      Some("unknown shared string " + index.to_string())
    @xlsx.InvalidStyleId(index~) =>
      Some("unknown cell style " + index.to_string())
    @xlsx.InvalidCellRef(value~) => Some("invalid cell address " + value)
    @xlsx.EncryptedPackage => Some("it is encrypted")
    _ => None
  }
}

///|
fn read_intake_workbook(bytes : BytesView) -> @xlsx.Workbook raise {
  let limits = @xlsx.ReadLimits::with_values(
    max_package_bytes=MAX_WORKBOOK_BYTES,
    max_archive_entries=4096,
    max_entry_uncompressed_bytes=16_000_000,
    max_total_uncompressed_bytes=64_000_000,
    max_xml_part_bytes=16_000_000,
    max_total_xml_bytes=64_000_000,
    max_materialized_cells=500_000,
    max_workbook_sheets=64,
  )
  let book = read_checked_package(bytes, limits) catch {
    @xlsx.InvalidXml(msg="selection reference invalid") =>
      raise UnsupportedWorkbookSelection
    @xlsx.ResourceLimitExceeded(kind~, limit~, actual~) =>
      raise WorkbookLimitExceeded(kind~, limit~, actual~)
    error => {
      guard reader_problem(error) is Some(problem) else { raise error }
      raise InvalidTemplate("Cannot read the workbook: " + problem)
    }
  }
  // The worksheet keeps all records, but address lookups only see one.
  // Check canonical references before any template or input lookup.
  for sheet in book.sheets() {
    let seen : Map[String, Unit] = Map([])
    for cell in sheet.cells {
      check_stored_cell(sheet, cell)
      guard !seen.contains(cell.reference) else {
        raise InvalidTemplate(
          "Duplicate cell " +
          sheet.name +
          "!" +
          cell.reference +
          ". Keep one cell record per address and save the workbook again.",
        )
      }
      seen[cell.reference] = ()
    }
  }
  book
}
