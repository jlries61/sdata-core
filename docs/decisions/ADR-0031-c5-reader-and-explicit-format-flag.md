---
id: ADR-0031
title: "C4.5/C5.0 reader (File_IO.C5) and an explicit-format flag through Open_Input and Execute_USE"
status: Accepted
date: 2026-12-28
related:
  - ../../../sdata/doc/adrs.md (sdata ADR-085 -- the language-surface decision this implements)
  - ../../../sdata/doc/specs/2026-12-28-c5-input-format-design.md
  - ADR-0026-missing-value-tokens.md
  - ADR-0027-declared-column-types.md
---

# ADR-0031: C4.5/C5.0 reader and an explicit-format flag

## Status

Accepted.

## Context

sdata ADR-085 makes Quinlan's C4.5 / C5.0 (See5) format a read-only input format: a `.names` file
declaring the attributes, beside a `.data` / `.test` / `.cases` file of comma-separated cases. Two
things in this crate stood in the way:

1. **No reader could do it.** The CSV reader splits on `"` (C5 has no quoting, and real data
   contains `"` inside values) and knows nothing of backslash escapes. A C5 mode inside the CSV
   reader would have meant threading a second grammar through a large, settled reader.
2. **`Open_Input` could not tell an explicit format from the default.** It received only `Fmt`,
   and a recognised extension overrode it. The C5 rule needs exactly that distinction: for the three
   C5 extensions, an explicit `/FMT=` or `--infmt` decides; otherwise the file is C5 only when its
   `.names` partner exists, so `.data` files without one keep loading as CSV.

## Decision

1. **A separate reader, `SData_Core.File_IO.C5`** (public child, alongside CSV/ODF/OOXML), with the
   grammar in `SData_Core.File_IO.C5_Syntax` (`Parse_Names`, `Split_Data_Line`). It parses the
   `.names` file in full, and validates `/TYPES=`, before clearing the table, so a syntax error
   leaves the previous dataset intact. It reuses the shared helpers rather than copying them:
   declared types (ADR-0027), missing tokens (ADR-0026, numeric columns only), number parsing,
   the capped warnings, and charset loading (`/CHARSET=` applies to both files).
2. **`Format_Type` gains `C5`.** The enum is shared by input and output, so `Open_Output` raises
   `C5 format is read-only (USE only)` and `Execute_SAVE`'s default-extension `case` maps C5 to "".
3. **`Fmt_Specified : Boolean := False`** is the last parameter of both `File_IO.Open_Input` and
   `Commands.Execute_USE`, and `Config.Input_Format_Specified` records an explicit `--infmt` for the
   consumer to pass along. `Fmt_Specified` matters **only** for `.data` / `.test` / `.cases`; the
   `.csv` / `.ods` / `.xlsx` precedence is unchanged. This mirrors `Execute_SAVE`'s existing
   `Fmt_Specified` and `Open_Output`'s `Honor_Extension`.
4. **`Execute_USE` with `Fmt_Specified` and `Fmt = C5`** appends `.DATA` to a name with no
   extension before FPATH resolution, instead of `Full_Path`'s `.CSV` (as `SAVE /FMT=ODF` picks
   `.ODS`). The `Has_Ext` test that `Execute_SAVE` already used moved to package level so both share
   it, and `Full_Path` uses it too in place of its identical local copy.

## Consequences

- Both new parameters are defaulted and last, so existing callers compile and behave unchanged:
  data-vandal builds with no source change and gains C5 reading through the extension rule. Adding
  C5 to data-vandal's own format names and help is a separate follow-up.
- With no partner and no explicit format, a `.data` file is read exactly as before.
- An explicit C5 format with no partner raises `Script_Error` naming both candidates tried.
- Line-wrapped cases are not supported; they surface as wrong-field-count warnings, not as a silent
  misparse.
