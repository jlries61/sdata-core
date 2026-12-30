# Architecture Decision Records

This directory holds ADRs for decisions made **within** sdata-core after its
extraction from the sdata interpreter — but it is **not** the complete record of
post-extraction decisions about this crate. sdata's own ADR series
(`../sdata/doc/adrs.md`, numbered `ADR-NNN` — distinct from this directory's
`ADR-NNNN`) keeps growing after the extraction, and several of those later
entries are decisions about *this crate's* public surface (`Commands`,
`Evaluator`), recorded there simply because the deciding session was rooted in
sdata. **Check both series** before assuming a structural question is settled
or unsettled; this crate's own source comments cite sdata's ADRs directly
(`grep -rn "ADR-0[0-9][0-9]" src/`) with no local copy to resolve against.

Historical entries in `../sdata/doc/adrs.md` relevant to this crate, current as
of 2026-07-24 (sdata's series continues to grow — check its own index table
for anything numbered past ADR-049 before assuming this list is complete):

- **ADR-039** — extraction of sdata-core as a separate Alire crate
- **ADR-040** — sdata-core deliberately holds no lexer / AST / parser (closed
  Ada enums can't be shared across applications)
- **ADR-041** — auto-detection of subscripted columns at USE time
- **ADR-042** — `Execute_OUTPUT_Table` as a parallel entry point for the
  data-vandal-style "OUTPUT writes the dataset" semantics
- **ADR-043** — per-application version constants (sdata-core's version is
  independent of sdata's)
- **ADR-045** — promoting the reserved-keyword USE warning into sdata-core
  (`Commands.Warn_Reserved_Columns`), keeping per-consumer keyword lists
- **ADR-046** — `Execute_AGGREGATE` design (active-BY grouping, build-and-swap,
  aggregate metadata side-table) — cited directly in `commands.ads`/`.adb`
- **ADR-047** — `Execute_TRANSPOSE` design (type-uniformity, union-of-IDs,
  max-K padding, output-collision rules) — cited directly in
  `commands.ads`/`.adb`
- **ADR-048** — `Execute_STATS` design (transposed-AGGREGATE layout,
  shared group-scan helper)

Use the ADRs in *this* directory for decisions this crate's own contributors
made about its internal structure (e.g. the `Table` decomposition, ADR-0007).
Use sdata's series above for decisions about this crate's public command
surface that were made from a session rooted in sdata — which, given both
consumers' `CLAUDE.md` files correctly instruct editing this crate's `src/`
directly, is common, not exceptional.

## Index

| # | Title | Status | Date |
|---|---|---|---|
| [ADR-0001](ADR-0001-adopt-ssd-with-library-crate-adaptations.md) | Adopt SSD methodology with library-crate adaptations | Accepted | 2026-05-22 |
| [ADR-0002](ADR-0002-pin-consumer-tests-to-sdata-tags.md) | Pin consumer-tests CI to sdata release tags | Accepted | 2026-05-26 |
| [ADR-0003](ADR-0003-exclude-data-vandal-from-ci.md) | Exclude data-vandal from consumer-tests CI | Accepted | 2026-05-22 |
| [ADR-0004](ADR-0004-commands-encapsulates-runtime-mutations.md) | Commands package is the sole write surface for Config.Runtime | Accepted | 2026-05-26 |
| [ADR-0005](ADR-0005-options-validation-length-only-in-core.md) | OPTIONS validation: length in core, semantics in consumers | Accepted | 2026-05-26 |
| [ADR-0006](ADR-0006-resolve-use-defaults-in-core.md) | USE-default resolution centralized in core via Resolve_Use_Defaults | Accepted | 2026-06-11 |
| [ADR-0007](ADR-0007-decompose-table-package.md) | Decompose SData_Core.Table behind an unchanged facade (Columns + Backing_Store + Sorting + Grouping) | Accepted | 2026-06-12 |
| [ADR-0008](ADR-0008-defer-commands-namespacing.md) | Defer SData_Core.Commands sub-namespacing; record trigger conditions | Accepted | 2026-07-24 |
| [ADR-0009](ADR-0009-cross-repo-session-tracking.md) | SSD tracking follows the crate, not the session's working directory | Accepted | 2026-07-24 |
| [ADR-0010](ADR-0010-set-let-storage-class-hard-error.md) | SET/LET storage-class redefinition is a hard error, not an implicit conversion | Accepted | 2026-07-25 |
| [ADR-0011](ADR-0011-eav-disk-spill-schema.md) | Disk spill moves from one-SQLite-column-per-data-column to an EAV schema | Accepted (amended) | 2026-07-28 |
| [ADR-0012](ADR-0012-scalar-array-storage-class-hard-error.md) | LET/SET/DIM scalar<->array redefinition is a hard error, extending ADR-0010's precedent | Accepted | 2026-08-18 |
| [ADR-0013](ADR-0013-group-boundaries-key-partition-not-sort-dependent.md) | New Table.Partition_By_Key primitive replaces adjacency-based grouping; BY stops sorting the table | Accepted | 2026-08-19 |
| [ADR-0014](ADR-0014-array-element-reference-hard-error.md) | Array-element references (read and write) raise Script_Error, not Program_Error, on invalid reference | Accepted | 2026-08-21 |
| [ADR-0015](ADR-0015-array-kind-replacement-symmetric-rules.md) | DIM/ARRAY array-kind replacement follows design.md symmetrically | Accepted | 2026-08-22 |
| [ADR-0016](ADR-0016-clen-default-and-load-truncation-warning.md) | --clen defaults to 256 per design.md; Table.Coerce_Value warns on truncation | Accepted | 2026-08-23 |
| [ADR-0017](ADR-0017-ooxml-absolute-target-path.md) | OOXML relationship Target resolution branches on absolute vs. relative form | Accepted | 2026-08-24 |
| [ADR-0018](ADR-0018-duplicate-column-name-warning.md) | Duplicate column name warning + ODF/OOXML "last occurrence wins" row-loading fix (amended) | Accepted (amended) | 2026-08-24 |
| [ADR-0019](ADR-0019-scan-window-any-nonnumeric-forces-character.md) | CSV scan-window type inference: any non-numeric value in the window forces character | Accepted | 2026-08-24 |
| [ADR-0020](ADR-0020-coercion-warning-cap.md) | Cap non-numeric-value coercion warnings at 10 per USE source file | Accepted | 2026-08-25 |
| [ADR-0021](ADR-0021-charset-ascii-hardfail.md) | CSV /CHARSET=ASCII violations hard-fail USE and SAVE instead of warning and continuing | Accepted | 2026-08-29 |
| [ADR-0022](ADR-0022-retire-quiet-mode-unify-local-echo.md) | Retire SData_Core.Config.Quiet_Mode; SData_Core.IO.Local_Echo is the sole console-output-suppression flag | Accepted | 2026-08-31 |
| [ADR-0023](ADR-0023-virtual-array-element-per-element-storage-class-dispatch.md) | Virtual-array element writes dispatch LET/SET by the resolved constituent's storage class, not the array-level flag | Accepted | 2026-09-04 |
| [ADR-0024](ADR-0024-use-time-array-detection-skips-scalar-collision.md) | USE-time subscripted-column auto-detection skips a base name that already exists as a scalar, instead of aborting | Accepted | 2026-09-05 |
| [ADR-0025](ADR-0025-use-time-array-collision-auto-undefine.md) | USE/reshape-time column load auto-undefines a colliding pre-existing array registration, instead of silently shadowing it | Accepted | 2026-09-05 |
| [ADR-0026](ADR-0026-missing-value-tokens.md) | CSV/ODF/OOXML I/O: user-declared MISSING-value tokens (read-side list, write-side single token; amended: ODF/OOXML read-side support) | Accepted (amended) | 2026-09-26 |
| [ADR-0027](ADR-0027-declared-column-types.md) | Declared column types (USE /TYPES=): one shared applier, a lock in every reader, and warning parity across formats | Accepted | 2026-09-25 |
| [ADR-0028](ADR-0028-hashed-set-duplicate-column-check.md) | Hashed-set membership instead of linear scan for duplicate-column-name detection (fixes O(n^2) header pass, sdata-core#156) | Accepted | 2026-10-08 |
| [ADR-0029](ADR-0029-amortized-column-cursor-cache-append.md) | Amortize Add_Column's cursor-cache maintenance instead of a full rebuild on every insert (second, independent O(n^2) found verifying ADR-0028, sdata-core#156) | Accepted | 2026-10-08 |
| [ADR-0030](ADR-0030-extract-parse-expression-subunit.md) | Extract Parse_Expression into its own subunit (sdata SOFTWARE_STANDARDS_REVIEW.md SSR-2-PARSE-EXPRESSION, no public-API change) | Accepted | 2026-10-12 |
| [ADR-0031](ADR-0031-c5-reader-and-explicit-format-flag.md) | C4.5/C5.0 reader (File_IO.C5) and an explicit-format flag through Open_Input and Execute_USE (sdata ADR-085) | Accepted | 2026-12-28 |
| [ADR-0032](ADR-0032-column-prefix-for-unnamed-columns.md) | Column_Prefix through Execute_USE and Open_Input names the columns that have no header name (sdata ADR-088) | Accepted | 2026-12-29 |

## Numbering

ADRs in this directory use four-digit zero-padded numbers (`ADR-NNNN-…`)
starting at `0001`. This is independent of sdata's `ADR-039`-style numbering;
the two series do not overlap by design. When a sdata-side ADR is materially
relevant to a sdata-core decision, link to it explicitly.

## Format

Roughly the Michael Nygard template:

1. **Status** — Proposed / Accepted / Deprecated / Superseded by ADR-NNNN
2. **Context** — the problem and the forces in play
3. **Decision** — what we chose
4. **Consequences** — positive, negative, and neutral; trade-offs incurred

Each ADR opens with YAML frontmatter (date, status, supersedes/superseded-by
pointers if any, related PR / audit-finding references) so tooling can read
the metadata without parsing prose.
