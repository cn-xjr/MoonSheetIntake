# XLSX interoperability fixtures

Run `moon run scripts/check_fixtures.mbtx wasm` from the repository root.
The test runs the CLI against checked-in XLSX bytes. Excel and LibreOffice are
only needed to make new fixtures. CI runs the fixtures on Wasm on all three
operating systems and on native on Linux and macOS.

| File | Source and content | Expected result |
| --- | --- | --- |
| `excel-quote-template.xlsx` | Excel quote template. Inline USD/EUR list, quantity 1–100, positive unit price. | Same compiled policy as the cross-sheet list. |
| `excel-cross-sheet.xlsx` | Excel quote with `Options!$A$1:$A$2` as the list source. Excel saves the list as an `x14` rule alongside the two standard numeric rules. | Compiles all three rules and reads the options from the approved workbook. |
| `excel-mixed-extended.xlsx` | Excel quote with valid standard numeric rules and an `x14` list with the relative source `Options!A1:A2`. | Rejects the entire template with status 2 and an A2:A3 diagnostic. |
| `excel-named-range.xlsx` | Excel quote whose list source is the workbook name `AllowedCurrencies`, pointing to `Options!$A$1:$A$2`. | Compiles the static name and validates the same accepted and rejected Excel submissions. |
| `excel-quote-accepted.xlsx` | Excel returns EUR/1/19.95 and USD/100/0.25. | Exports two typed rows. |
| `excel-quote-rejected.xlsx` | Excel returns an unlisted currency at A2, zero unit price at C2, and quantity 101 at B3. | Reports all three addresses and exports no rows. |
| `excel-shared-formula.xlsx` | Excel stores 249 formulas at B2:B250. B4 is a shared follower with a cached value and no formula text of its own. | Reports a formula finding at every formula cell, including B4, and exports no rows. |
| `truncated-quote.xlsx` | First 128 bytes of the accepted Excel quote. | Emits an error and continues the batch. |
| `excel-calc-policy.xlsx` | Independently authored Excel policy for sheet `Munka1`. B1:B26 requires integers 1–26 and C1:C26 allows text `___` or `N/A`. | Applies both rules to a Calc submission regardless of the submission's own metadata. |
| `calc-returned.xlsx` | LibreOffice Calc regression workbook, with its original whole-row selection `27:27` and author field cleared. | Exports the same 52 values as the single-cell copy. The saved selection has no effect. |
| `calc-single-cell-selection.xlsx` | Same Calc workbook with the selection's `sqref` changed from `27:27` to `A27`. | All 52 governed numeric and shared-string values are exported. |

## Provenance and licenses

The text regression fixtures use fictional supplier rows on sheet 供应.商.
The three openpyxl templates have the same columns and differ only in their
optional note length rule. The two XlsxWriter returns use shared strings.

| Template | Return | Expected result |
| --- | --- | --- |
| openpyxl-max3.xlsx | xlsxwriter-cr.xlsx | D2 contains a, carriage return, b. Accept and export three characters. |
| openpyxl-exact9.xlsx | xlsxwriter-cr.xlsx | Reject D2 and omit rows. The escape in the XML is not nine characters of user input. |
| openpyxl-text.xlsx | xlsxwriter-literal.xlsx | D3 contains the seven literal characters `_x0041_`. Preserve them in the exported row. |

These five workbooks were generated for this project with
[openpyxl 3.1.5](https://pypi.org/project/openpyxl/3.1.5/) (MIT) and
[XlsxWriter 3.2.5](https://pypi.org/project/XlsxWriter/3.2.5/) (BSD-2-Clause).
The data is distributed under Apache-2.0. Neither tool is needed to run the checks.

The `excel-*.xlsx` files were created for this project in Microsoft Excel
16.0 (build 20625) using fictional data. Excel saved the native XLSX packages
with personal workbook properties removed. The truncation was made from that
generated data. These fixtures use this repository's [Apache-2.0 license](../../LICENSE).
[Excel validation API](https://learn.microsoft.com/en-us/office/vba/api/excel.validation.add)

The two `calc-*.xlsx` files derive from a LibreOffice QA workbook written by
LibreOfficeDev 7.3.0.0.alpha0, build `6b851810d43e4a9ea8119d97436f658593ff8f1b`
as recorded in `docProps/app.xml`. The source file is pinned below. The first
copy changes only `docProps/core.xml` to clear the author field. The second also
changes the worksheet selection. Cell contents and rules are unchanged between
the two copies. The upstream source SHA-256 is
`4afb117e21fe531e77ccbc5f3a9d7bd9fbdb898f10a60e944050ee764563815e`.
The Calc fixtures are distributed under [MPL-2.0](MPL-2.0.txt).
[Pinned upstream fixture](https://github.com/LibreOffice/core/blob/537cb82be8fa021fd9382cca874645c75daaef20/sc/qa/unit/data/xlsx/tdf144642_RowHeight_10mm_SavedByCalc.xlsx) · [LibreOffice licensing](https://www.libreoffice.org/licenses/)
