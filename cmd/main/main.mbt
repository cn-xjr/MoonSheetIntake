///|
#cfg(target="native")
extern "C" fn exit_process(code : Int32) -> Unit = "exit"

///|
#cfg(target="wasm")
#unsafe_skip_stub_check
fn exit_process(code : Int32) -> Unit = "moonbitlang/async" "runtime/exit"

///|
async fn read_workbook(path : String) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  guard file.kind() is Regular && file.size() <= 16_000_000L else {
    fail("Expected a regular XLSX file of up to 16 MB")
  }
  let buffer = Buffer()
  while file.read_some(max_len=65_536) is Some(chunk) {
    if buffer.length() + chunk.length() > 16_000_000 {
      fail("Workbook exceeds 16 MB")
    }
    buffer.write_bytesview(chunk)
  }
  buffer.to_bytes()
}

///|
async fn run() -> Int32 {
  let args = @env.args()
  guard args.length() >= 5 && args[1] == "verify" else {
    fail(
      "Usage: sheetintake verify [--header-row N] TEMPLATE.xlsx SHEET SUBMISSION.xlsx ...",
    )
  }
  let (offset, header_row) = if args[2] == "--header-row" {
    guard args.length() >= 7 else {
      fail("--header-row N requires XLSX paths and a sheet")
    }
    (
      4,
      Some(
        @string.parse_int(args[3]) catch {
          _ => fail("--header-row must be an integer")
        },
      ),
    )
  } else {
    (2, None)
  }
  let template = @intake.compile_template(
    read_workbook(args[offset])[:],
    args[offset + 1],
    header_row?,
  ) catch {
    error =>
      fail(
        "Template " +
        Json::string(args[offset]).stringify() +
        ": " +
        error.to_string(),
      )
  }
  let mut exit_code = 0
  for path in args[offset + 2:] {
    let report = try {
      let findings = @intake.validate_submission(
        template,
        read_workbook(path)[:],
      )
      if !findings.is_empty() {
        exit_code = exit_code.max(1)
      }
      Json::object({
        "file": Json::string(path),
        "findings": Json::array(findings.map(item => ToJson::to_json(item))),
      })
    } catch {
      error => {
        exit_code = 2
        Json::object({
          "file": Json::string(path),
          "error": Json::string(error.to_string()),
        })
      }
    }
    @stdio.stdout.write(report.stringify() + "\n")
  }
  exit_code
}

///|
async fn main {
  let code = run() catch {
    error => {
      @stdio.stderr.write(error.to_string() + "\n")
      2
    }
  }
  exit_process(code)
}
