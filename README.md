# MoonSheetIntake · Excel 回表校验

Validate returned XLSX forms against cell rules in the approved workbook.
The library and CLI help teams check supplier quotes, registration sheets and
other fixed-layout submissions before importing their values.

Keep the approved template separate from returned files. A supplier can
paste an invalid quantity into Excel or change the dropdown in the returned
workbook. MoonSheetIntake checks the values against your approved rules.

| Task | CLI | MoonBit entry points |
| --- | --- | --- |
| Check one form and import typed rows | `verify --header-row 1 --include-rows` | `compile_template`, `inspect_rows` |
| Review the accepted inputs | `describe --policy` | `compile_policy`, `describe_workbook_policy` |
| Check fixed IDs, conditional fields and cross-sheet keys | `verify --policy` | `compile_policy`, `inspect_workbook` |
| Compare two policy versions | `compare --policy` | `compare_workbook_policies` |
| Reject the whole delivery on duplicate keys or errors | `verify --policy FILE --atomic` | `inspect_batch` |

Use the [Mooncakes library](https://mooncakes.io/docs/cn-xjr/moonsheetintake)
from an application or run the CLI from a source checkout. The library
accepts workbook bytes. The CLI handles files and directories.

**Upgrading** — Recheck stored submissions before importing them. No API or policy migration is required.

- 0.1.3 accepts dropdown answers that Excel stores as numbers, dates, times or logical values, ignores the space after a comma in a typed-in list, and reads files that omit row or cell addresses or save whole-column ranges.
- 0.1.2 tells ISO date cells and unknown cell types apart from text, reads numbers written with XML character references, and rejects cells whose address disagrees with their row number.
- 0.1.1 rejects duplicate worksheet coordinates and checks whole quantities against their original decimal spelling.

## Quick start · 快速上手

安装 MoonBit 1.0.0-rc3 后，从源码运行下面的演示，无需准备 Excel 文件。演示会生成报价模板和回表，
然后验证模板对比、合格数据导出、错误定位及批处理恢复。

```sh
git clone https://github.com/cn-xjr/MoonSheetIntake.git
cd MoonSheetIntake
moon update
moon run scripts/demo.mbtx wasm
```

The demo prints its generated workbook directory and JSON results. For the full
test matrix, see the [GitHub Actions workflow](.github/workflows/ci.yml).

### Import supplier quotes

From the repository root, try the checked-in Excel files. No spreadsheet
editor is required. This example deliberately submits a bad quote first.

```sh
moon run --target wasm cmd/main -- verify --header-row 1 --include-rows fixtures/xlsx/excel-quote-template.xlsx Quote fixtures/xlsx/excel-quote-rejected.xlsx fixtures/xlsx/excel-quote-accepted.xlsx
```

Expect exit **1** and two JSON lines. The first line reports an invalid
currency at A2, a nonpositive price at C2 and a quantity above 100 at B3.
It contains no rows. The second line contains two accepted rows, including
`{"row":2,"fields":{"Currency":"EUR","Quantity":1,"Unit Price":19.95}}`.
Remove the rejected filename to get exit **0**. Use the separate
`--atomic` workflow below if the two files must be released together.

Run `moon run scripts/check_fixtures.mbtx wasm` to test XLSX files from Excel
and LibreOffice, plus openpyxl and XlsxWriter. The fixture notes list sources, licenses, and expected results.
[XLSX fixture catalog](fixtures/xlsx/README.md)

## Validate a batch

Run the CLI from a source checkout.
Run `moon run --target wasm cmd/main -- --help` to see commands, or append
`verify --help`, `describe --help`, or `compare --help` after the separator
for command options and exit statuses.

```sh
moon run --target wasm cmd/main -- verify --header-row 1 approved.xlsx Quote returned-a.xlsx returned-b.xlsx
```

The command emits one JSON line per submission in argument order. Exit status
0 means all submissions pass, 1 means a submission violates an approved rule,
and 2 means an input could not be verified. The batch continues after an unreadable
submission. Template errors end the batch. Findings identify the sheet, cell,
reason code and expected rule without including submitted cell values.

For a folder of returned forms, choose `--submission-dir` in place of explicit
submission paths:

```sh
moon run --target wasm cmd/main -- verify --submission-dir ./inbox --header-row 1 approved.xlsx Quote
```

The command scans one directory in deterministic filename order. It matches
`.xlsx` without regard to case and skips hidden entries, Excel lock files and
the approved template itself. A hidden entry starts with a dot on Linux and
macOS and has the hidden attribute on Windows. Matching nonregular entries
and unreadable workbooks produce individual errors. An empty selection exits
with status 2.

Add `--include-values` to pass accepted data to an import pipeline:

```sh
moon run --target wasm cmd/main -- verify --include-values --header-row 1 approved.xlsx Quote returned-a.xlsx
```

Each passing JSON line gains a `values` array of `{"cell":"A2","value":"EUR"}`
entries. Only rule-covered cells are exported, in stable address order. Stored
numbers are JSON numbers, missing cells are `null`, and text stays text. A
dropdown answer is exported as the approved option text.
Rejected or unreadable submissions have no `values` field. Treat opt-in output
as submitted data when storing or routing it.

For templates with preallocated input rows, add `--skip-empty-rows` or pass
`skip_empty_rows=true` to either submission API. This skips a row only when
all of its rule-covered cells are missing or empty text. Any entered value,
including whitespace or a formula, activates the row and all of its rules.
Skipped rows produce no exported cells. A submission with no active rows
yields `empty_submission`. By default every governed row is validated.

Use `--unique-by "Supplier SKU"` with `--header-row N` to enforce a key across
the participating rows of each returned workbook. The selected header must have
a rule-covered cell in every governed row. Keys must be filled and are matched
as exact stored text or numbers. A duplicate points to the first matching cell.
Use `unique_by="Supplier SKU"` with the submission APIs for the same check.
Repeat the CLI flag, for example `--unique-by Supplier --unique-by SKU`, to
require the combination to be unique even when individual values repeat.
Use `unique_by_columns=["Supplier", "SKU"]` in the library. Every key
component must be filled. The first listed column identifies duplicate rows.

For row-oriented imports, choose `--include-rows` with `--header-row N`:

```sh
moon run --target wasm cmd/main -- verify --header-row 1 --include-rows approved.xlsx Quote returned.xlsx
```

Passing reports contain a `rows` array, ordered by original Excel row number.
Each item has `row` and `fields`, a JSON object keyed by bound header labels.
A governed missing cell is `null`. A field with no rule on that row is omitted.
Rejected or unreadable workbooks produce no rows. This mode is an alternative
to `--include-values` and supports both empty-row skipping and row uniqueness.
Use `inspect_rows(template, bytes)` from the library.

```sh
moon run scripts/demo.mbtx wasm
```

The demo generates XLSX files for a supplier quote, checks a valid submission
and identifies a wrong currency, out-of-range quantity, zero unit price and short SKU in another, even
after the returned workbook adds that currency to its local dictionary.
A damaged file between submissions exercises batch recovery.

The library and CLI cap XLSX input at 16 MB compressed, 64 MB total expanded,
16 MB per archive entry, 4,096 entries, 64 sheets, and 500,000 materialized
cells per workbook. The XLSX reader also applies its parser limits. A workbook
that exceeds a limit produces an error. Batch verification continues with the
next workbook.

Use `--reject-uncovered` with `--header-row N` to catch pasted entries beyond
the approved input area. Below the bound header, a stored value or formula in
a bound column must have an approved rule at that address. Blank cells and
unbound columns do not participate. This check runs before value validation
and prevents export until the unexpected entries are corrected. In the
library, pass `reject_uncovered=true` to any submission API.

## Reuse a workbook policy

Save your acceptance settings in a UTF-8 JSON file such as `policy.json`:

```json
{
  "version": 1,
  "sheets": [
    {
      "sheet": "Quote",
      "header_row": 1,
      "skip_empty_rows": true,
      "unique_by": ["Supplier SKU"],
      "reject_uncovered": true
    },
    {"sheet": "Shipping", "header_row": 1}
  ]
}
```

```sh
moon run --target wasm cmd/main -- describe --policy policy.json approved.xlsx
moon run --target wasm cmd/main -- verify --policy policy.json --include-rows approved.xlsx returned.xlsx
```

Policy files and the library's policy parser accept up to 65,536 UTF-8 bytes.
The CLI ignores a leading byte order mark.
The version must equal 1 and each supplied header row must be an integer
from 1 through 1,048,576. Both fields are checked exactly in decimal.
For example, 10e-1 denotes 1, while 1.00000000000000001 fails before any
submission is processed.

Every listed sheet is required. Findings include the sheet and cell. Export
fields appear under `sheets` only after the entire submitted workbook passes.
Sheet order follows the policy. Unlisted sheets are outside the policy.
The usual `--submission-dir` and export options work with `--policy`.
Omit the positional sheet name and per-sheet flags when using a policy file.
Invalid JSON, unknown options, duplicate sheets, and unbound key columns
are reported before the batch starts. The workbook policy supports up to
100,000 governed cells in total. The library exposes `parse_policy`,
`compile_workbook_policy`, `describe_workbook_policy`, and `inspect_workbook`.

## Protect template identity

Add `"fixed":["F1","A3:B12"]` to a sheet in the policy to pin a version
label or prefilled item IDs. Each address must match the approved value and
type, even on skipped rows. A missing cell differs from empty text. Text,
finite numbers, booleans and ISO date cells (`t="d"`) are supported. A date
matches only a date with the same stored spelling, never text that looks the
same. Merges, formulas, error values and unknown cell types cannot serve as
approved literals. Submitted changes report `fixed_mismatch`
without disclosing the value. Only cells with input rules enter exports.
A fixed-only sheet can serve as a version page. Fixed ranges must be disjoint
and count toward the shared 100,000-cell budget in addition to input rules.

Use `compile_policy(approved[:], json_text[:])` for complete JSON policies.
The original `parse_policy` and `compile_workbook_policy` pair supports the
basic SheetPolicy fields and rejects extensions it cannot represent.

## Add input rules to an existing form

A policy can supply missing rules on a worksheet, including a workbook with
no native Excel validations. Save the following as `orders.json` and run
`moon run --target wasm cmd/main -- describe --policy orders.json orders.xlsx`.

```json
{"version":1,"sheets":[{"sheet":"Orders","header_row":1,"skip_empty_rows":true,"fields":[
  {"range":"A2:A50","type":"text","min":3,"max":12},
  {"range":"B2:B50","type":"whole","min":0},
  {"range":"C2:C50","type":"decimal","min":0,"allow_blank":true},
  {"range":"D2:D50","type":"text","enum":["Pickup","Courier"]},
  {"range":"E2:E50","type":"text","allow_blank":true}
]}]}
```

Use the headers `ID`, `Qty`, `Price`, `Mode` and `Note` in A1:E1.
Completely empty input rows are skipped in this example.
Each sheet supports up to 1,024 field definitions. Each uses one uppercase
A1 rectangle. Bounds are inclusive and optional. Whole numbers are signed
32-bit integers and decimals are finite binary64 numbers. Text bounds count
length, with the same Unicode checks as native rules. Text enumerations allow
1–1,024 distinct nonempty strings, all within the specified length bounds.
Fields are required unless `allow_blank` is true. Overlap with another field
or a native rule is an error. All inputs share the same coverage, header,
key, row skipping and workbook budget checks.

## Review the approved policy

```sh
moon run --target wasm cmd/main -- describe --header-row 1 approved.xlsx Quote
```

`describe` compiles the approved workbook and prints its effective rules as one
JSON object. It reports the number of covered cells, bound headers and one entry
per validation area, including the blank policy, operator and resolved operands.
For example, a dropdown points to its accepted strings even when they were read
from a separate sheet. Review the report before distributing a template or save
it as a CI artifact. A template compilation failure exits with status 2 and
produces no report.

Compare two revisions before distributing a replacement template:

```sh
moon run --target wasm cmd/main -- compare --header-row 1 base.xlsx candidate.xlsx Quote
```

The JSON report lists changed cell addresses and reason codes for rule coverage,
rule kind or thresholds, accepted dropdown values, blank policy, and bound
headers. Reordering or duplicating dropdown options and splitting a range into
equivalent validation areas leave the comparison unchanged. Numeric rules are
compared by compiled operator and operands. Exit status is 0 for identical
policies, 1 for tracked changes, and 2 for an unreadable or invalid template.
The library exposes the same check as `compare_templates(previous, candidate)`.

## Library

### Install from Mooncakes

With MoonBit 1.0.0-rc3, create a consumer outside the source checkout.
In an existing module, run only the last two commands.

```sh
moon new --user local --name quote_demo quote_demo
cd quote_demo
moon update
moon add cn-xjr/moonsheetintake@0.1.3
```

Add this import to the root `moon.pkg` and the function below to
`quote_demo.mbt`. Your application supplies the two XLSX files as bytes.

```moonbit
import {
  "cn-xjr/moonsheetintake" @intake,
}
```

```moonbit
pub fn read_registration(approved : Bytes, returned : Bytes) -> @intake.RowSubmission raise {
  let template = @intake.compile_template(approved[:], "Registration", header_row=1)
  @intake.inspect_rows(template, returned[:])
}
```

### Reject and correct a registration

For this test only, run `moon add moonbitlang/mbtexcel@0.4.0` to create
the workbook in memory. Append the following block to the same `moon.pkg`.

```moonbit
import {
  "moonbitlang/mbtexcel/xlsx",
} for "test"
```

Save as `registration_test.mbt` and run `moon test --target wasm --deny-warn`.
The first submission must identify the exact cell. Correcting that cell
must return the original text through the approved header.

```moonbit
///|
test "correct an invalid registration" {
  let book = @xlsx.Workbook::new()
  let sheet = book.add_sheet("Registration")
  sheet.set_cell("A1", "Session")
  sheet.add_data_validation_list("A2", ["Morning", "Afternoon"], allow_blank=false)
  let approved = @xlsx.write(book)
  sheet.set_cell("A2", "Evening")
  guard @quote_demo.read_registration(approved, @xlsx.write(book))
    is RejectedRows([issue]) else {
    fail("Expected one invalid session")
  }
  assert_eq((issue.cell, issue.code), ("A2", "invalid_value"))
  sheet.set_cell("A2", "Morning")
  guard @quote_demo.read_registration(approved, @xlsx.write(book))
    is AcceptedRows([row]) else {
    fail("Expected one corrected row")
  }
  assert_true(row.fields.get("Session") is Some(Text("Morning")))
}
```

For local development, place the consumer and the checkout side by side
and run `moon work init quote_demo MoonSheetIntake` in their parent directory.
This resolves the library from the local checkout instead of Mooncakes.

Consumers can match `AcceptedRows(rows)` for typed import data or
`RejectedRows(findings)` for cell-level diagnostics. Unreadable input raises
an error. The [public API test](consumer_test.mbt) verifies rejection and
successful revalidation with the same compiled template.

`compile_template(bytes, sheet)` returns an opaque Template from approved XLSX
bytes. Pass it to `validate_submission(template, bytes)` for each returned
workbook. The result contains findings in stable cell-address order. Template
rules are loaded once and submission validation metadata has no bearing on the result.
Use `inspect_submission(template, bytes)` to receive typed cells for a passing
submission or findings for a rejected one. Both APIs use the same rule checks.
Use `describe_template(template)` for the same policy report as the CLI.

The single-sheet API takes one worksheet with fixed cell addresses. It supports
dropdown lists matched exactly, static numeric comparisons, static text length, the
Excel blank policy, and space-separated A1 ranges with up to 100,000 covered
cells. The CLI accepts regular files up to 16 MB. Unsupported rule kinds,
overlapping ranges, malformed files and rules outside the supported
coordinate limits fail with a diagnostic. Formulas in submitted input cells are
reported for manual review, including shared formula followers with no local
formula text and cells in array output ranges with a stored master formula.
Bound headers and dropdown dictionary cells must also be literal.
Use matching sheet names and layouts for returned files.

Each worksheet must contain at most one cell record per address. Duplicate
records anywhere in a template or submission make the workbook ambiguous,
even if their values agree. The reader reports the sheet and address before
applying any rules. The CLI exits 2 and releases no rows for that workbook.
In atomic mode a read error blocks the entire batch.

The same applies when a cell is stored under a different row number than its
address states, for example A2 inside row 8. XLSX files may omit row numbers
and cell addresses. Such a row takes the row of its first cell, or follows the
previous row if that cell has no address either. Such a cell follows the
previous cell. Stored numbers with digit separators such as `1_0` are malformed
and also make the workbook unreadable.

Approved validation areas, bound headers, and dropdown source ranges must be
unmerged. In a returned workbook, any merge that touches a validated cell or
bound header yields a `merged_cell` finding before value checks. Its address
points to a governed cell and its expected text identifies the merge to undo.
Decorative merges outside governed cells are permitted.

Dropdown options can be inline text or come from a fixed absolute A1 source
in the approved workbook, such as `$D$2:$D$8` or `'Allowed Currencies'!$A$1:$A$2`.
The source must contain up to 1,024 literal, nonempty text cells in one row or
column. A list source can also use an unqualified defined name such as
`=AllowedCurrencies`. A name scoped to the validated sheet takes precedence
over a workbook-scoped name of the same spelling, ignoring case. The name
must refer directly to a sheet-qualified absolute range in the approved
workbook. External references, calculated or chained names, and blank or
non-text source cells prevent template compilation. Editing a returned
workbook's dictionary has no effect on accepted values.

For a list typed into the rule, such as `Yes, No` or `1,2,3`, the spaces after
a comma are not part of the option. Excel stores many of these answers as
numbers or logical values instead of text. An answer matches the option with
the same value if the option is one of the following:

- a decimal or percentage, such as `1`, `01`, `0.5` or `10%`
- a time or a date starting with the year, such as `9:30`, `2026/1/5` or `2026-01-05`
- `TRUE` or `FALSE` in any letter case

Exports, unique keys, conditions and references then use the approved option
text, so 1 and `1` are the same answer. A stored number that fits two different
options, as in `1,01`, is rejected. The meaning of options such as
`1/5/2026`, `1-5` or `$5` depends on the locale, and Excel shortens numbers over
15 digits. Format the input cells of such lists as Text in the approved
workbook, so that Excel stores the option itself. Lists that refer to a source
range and policy enumerations accept text cells only.

Numeric rules accept Excel's between, outside-range, equal, unequal, less-than
and greater-than comparisons, including the inclusive less-than and greater-than
variants. Between includes both endpoints. Whole rules use signed 32-bit integers,
and decimal rules compare finite XLSX numbers as binary64 without rounding.
Whole rules check the original decimal digits, including a scientific
exponent. For example, `1.0E0` is valid, while `1.0000000000000001` and
`1E-400` produce `invalid_value` even if a floating-point conversion would
give 1 or 0. This applies to Excel whole rules and policy-defined whole fields.
Thresholds must be literal numbers. Numeric text in a returned cell remains text.

Equivalent XML spellings of a stored number, such as `12`, `&#49;&#50;` and
`&#x31;&#x32;`, give the same value and pass the same exact checks. ISO date
cells and cells of an unknown type yield `invalid_value` in every input field,
including text fields.

Cell text is decoded once before checking headers, range-backed dropdowns,
keys and values. Excel's carriage return escape counts as one character.
A protected underscore preserves a literal such as `_x0041_` in JSON exports.
This applies to cell text, not formula syntax or policy labels.
[Excel string escapes](https://learn.microsoft.com/en-us/openspecs/office_standards/ms-oi29500/d34ae755-c53f-4a44-a363-c6dd3ee018a4)

Text length rules use the same comparison operators with nonnegative integer
thresholds. They apply to stored text without trimming. If counting Unicode
scalar values or UTF-16 code units would produce different acceptance decisions,
the cell yields `ambiguous_text_length` for review. This covers cases such as emoji
on a length boundary. Excel's Unicode counting can vary by compatibility version.
[Microsoft documentation](https://support.microsoft.com/en-us/excel/compatibility-versions)

Set `--header-row N` or pass `header_row=N` to `compile_template` to bind every
validated column to its approved literal header. Header labels in those columns
must be unique and outside the validation ranges. Missing, changed or
formula-based submitted headers yield `header_mismatch` before cell rules run.

The build matrix covers the library on Wasm, Wasm-GC, JavaScript and native,
and the CLI on Wasm plus native on Linux and macOS.

## Sources

Apache-2.0. Workbook I/O and coordinates use [mbtexcel](https://github.com/moonbitlang/office.mbt)
0.4.0. Filesystem and process I/O use [moonbitlang/async](https://github.com/moonbitlang/async)
0.22.9. Both dependencies use Apache-2.0. The demo creates fictional commercial
data using these libraries. The workflow addresses pasted values bypassing
Excel's validation prompts. [Microsoft data validation guidance](https://support.microsoft.com/en-gb/excel/display-or-hide-circles-around-invalid-data)

## Enforce row relationships

Add this member alongside `fields` in the Orders example to require delivery
instructions for courier orders.

```json
"conditions": [
  {"all":[{"field":"Mode","equals":"Courier"}],"require":"Note"}
]
```

On a fulfillment sheet with numeric `Shipped` and `Ordered` columns, use
`{"left":"Shipped","op":"le","right":"Ordered"}` as a condition to prevent
shipping more than the ordered quantity.

Use headers from your own form. Each must govern every input row with a
consistent type. Omit the guard for unconditional checks, or use one of
`all` / `any` with 1–16 exact, typed, nonblank equality tests. Numeric
comparisons support `lt le gt ge eq ne` and require both operands.
Blank rows skipped by policy are excluded. A locally invalid sheet must be
corrected before these checks run. Limits per sheet are 64 conditions and
one million predicate and action evaluations across governed rows.

## Match rows across sheets

For each order to name an existing catalog entry, include both sheets
in the policy and add this member to Orders.

```json
"references":[{"fields":["ID","Mode"],"sheet":"Catalog","target":["Code","Kind"]}]
```

The destination may appear later in the policy. Keys contain 1–16 distinct
headers on each side and match by position, with no text/number coercion.
Both sides require nonblank components on active rows. Parent keys must
be unique even when no order uses them. Checks run after local validation
succeeds on every sheet. A missing match, duplicate target or blank key
blocks the entire workbook. Each sheet can declare up to 32 references.
The sum of governed cell counts on both sides across all references may
not exceed one million.

## Review a policy rollout

```sh
moon run --target wasm cmd/main -- compare --policy old.json old.xlsx new.json new.xlsx
```

Compile both versions with their own workbook. The `changes` array (also
available via `compare_workbook_policies`) is ordered by sheet, A1 string
and change code. Each impact describes a single rule in isolation.

- `tightened` and `loosened` indicate the direction of a restriction, such
  as narrowing an inclusive interval or removing a fixed cell.
- `incompatible` flags structural changes, including exported sheet order,
  cell coverage, bound headers, rule kind or a different fixed value.
- `review` covers mixed directions, row skipping and unproven relationships.

The comparison ignores rule provenance, equivalent range splitting, key
order, paired reference order, guard order and dropdown order. Fixed values
are never printed. Exit 0 means no detected policy change, 1 means changes
and 2 indicates a read or compilation error. This is a review aid, not a
proof that every previously accepted submission will still pass.

## Release a batch only after all workbooks pass

```sh
moon run --target wasm cmd/main -- verify --atomic --policy orders.json --include-rows orders.xlsx east.xlsx west.xlsx
moon run scripts/orders.mbtx wasm
```

The script generates an approved form, policy and two regional orders. It
checks a tighter quantity threshold, missing input, altered version,
missing note, orphan SKU, duplicate key and successful resubmission. Use
`native` instead of `wasm` on a supported native host.

`--atomic` accepts explicit paths or `--submission-dir` with a workbook
policy. Every input sheet needs a header. A fixed-only sheet exports zero
rows. Each sheet's `unique_by` key also applies across locally valid files
in this batch, with both locations reported. Without a key that sheet has
no cross-file uniqueness check. References stay within one workbook.

The command emits one JSON object. Counts classify each file exactly once
as accepted, blocked by another file, rejected by rules or unreadable.
Omit `--include-rows` for diagnostics. Rows appear only when every file
passes, and `--include-values` is unavailable in this mode. Exit 1 means
rejection. Exit 2 takes priority for errors. Invalid configuration and
batch limits fail before output. Ordinary verify still processes each
submission independently.

Library callers pass `WorkbookFile(name, bytes)` or `FileError(name, message)`
to `inspect_batch(policy, inputs[:], include_rows=true)`. File names must
be distinct, nonblank and at most 4,096 UTF-16 units. A batch permits 1–64
files, 32 MB total XLSX bytes, 200,000 governed and fixed cells across
files and 4,000,000 UTF-16 units of validated field labels and text
(counted per row). The existing per-workbook limits also apply.
