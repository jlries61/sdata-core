---
id: ADR-0032
title: "Column_Prefix through Execute_USE and Open_Input names the columns that have no header name"
status: Accepted
date: 2026-12-29
related:
  - ../../../sdata/doc/adrs.md (sdata ADR-088 -- the USE /PREFIX= language decision this implements)
  - ../../../sdata/doc/specs/2026-12-29-use-prefix-design.md
  - ADR-0027-declared-column-types.md
---

# ADR-0032: Column_Prefix names the columns that have no header name

## Status

Accepted.

## Context

The CSV, ODF and OOXML readers name a column that has no usable header name `COL` followed by its
1-based position: every column of a CSV read with `Read_Header = False`, and a blank (or
unusable) header cell in any of the three. The literal `"COL"` was written into each reader. When a
consumer merges several headerless files, every one produces `COL1…`, so their columns collide and
the earlier file's data is replaced (sdata#143). sdata ADR-088 adds USE `/PREFIX=` to choose the
prefix, per statement or per merged input.

## Decision

`Execute_USE` and `File_IO.Open_Input` gain `Column_Prefix : String := "COL"`, threaded to
`Parse_CSV`, `Parse_ODF` and `Parse_OOXML`, which use it wherever they used the literal. It is a
parameter rather than runtime state, following `Declared_Types` (ADR-0027): each load gets its own
value, so a merge can give each input a different prefix and no later load can inherit one.

The consumer validates the prefix (sdata requires a letter or `_` followed by letters, digits or
`_`, at most 32 characters); this crate uses it as given. `Parse_C5` does not take it: a C4.5/C5.0
names file names every attribute. The MOCK dataset ignores it.

## Consequences

The default leaves every existing caller, data-vandal included, unchanged. Public specs changed
(`SData_Core.Commands`, `SData_Core.File_IO` and its CSV/ODF/OOXML children), so
`docs/api/reference.html` is regenerated.
