///|
/// Maximum supported XLSX package size in bytes.
pub const MAX_WORKBOOK_BYTES = 16_000_000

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
  @xlsx.read(bytes, limits~) catch {
    @xlsx.InvalidXml(msg="selection reference invalid") =>
      raise UnsupportedWorkbookSelection
    @xlsx.ResourceLimitExceeded(kind~, limit~, actual~) =>
      raise WorkbookLimitExceeded(kind~, limit~, actual~)
    error => raise error
  }
}
