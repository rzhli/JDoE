# Table Operations — specification v2 (P1, item 2)

Status: **scope A chosen (2026-10-31) and implemented** — `rowstate.jl`,
`operations.jl`, `.jdoe` row-state metadata; `Sort`/`Update` deferred (§5).
Evidence tags follow the build plan: *Observed* = read from the reference
tree; *Inferred* = engineering judgment. v2 adds the `.jmp` embedded-script
evidence that v1 lacked.

## 0. How the reference implementation handles table operations (Observed)

1. **An operation is a recorded script, and a derived table carries its
   provenance.** Every derived table in `Samples/Data/*.jmp` holds a table
   script named `Source` containing the *complete* JSL that produced it —
   e.g. `AdverseR Split.jmp`:
   `Try(Close(Data Table("AdverseR"), NoSave)); dt = Open("$Sample_Data/AdverseR.jmp"); dt << New Column("Indicator"); dt:Indicator << Set Each Value(1); dt << Split(...)`.
   `Source(Web("http://www.adiamor.com/"))` (`Diamonds Data.jmp`) shows the
   same slot records non-table origins.
2. **Eleven dialogs** (`JMP-en.xstr`): `Subset Split Sort Stack Transpose Join
   Merge Update Summary Concatenate` + `Missing Data Pattern`.
3. **New table by default** (`Output Table(...)` / `Output Table Name(...)` /
   `OutputTableName(...)` in every dialog — spaces in JSL names are not
   significant, so these are one identifier). In-place exceptions: Concatenate
   `Append to first table` (refused on locked/derived tables), Sort `Replace
   table`, Join's `Update` mode. **Linking** is a separate option: `Link to
   original data table` (Subset, Stack, Join).
4. **Row state is a per-row value, not a flag set.** Scripted as
   `Row State(i)`, predicates `Selected|Excluded|Hidden|Labeled( Row State() )`,
   `Color Of|Marker Of( Row State() )`, cast `As Row State(x)`, assignment
   `Row State(r) = Labeled State(1)`. Mutators: `Select Where` (13 `.jsl`),
   `Set Selected` (12 `.jmp`), `Invert Row Selection`, `Select Rows`,
   `Exclude`, `Hide`. **Selecting rows produces no table**; `Subset` with bare
   `Rows` consumes the current selection.
5. **Formula propagation is an operation parameter**: `Suppress formula
   evaluation`, `Save Formula`, `Copy formula`, `Save and evaluate formulas`.

## 1. Usage evidence

| operation            | `.jsl` uses (121 files) | `.jmp` embedded script | grammar status |
|----------------------|:--:|:--:|---|
| `New Column`         | 55 | yes | item 3 (formulas) |
| `Select Where`       | 13 | —   | Observed |
| `Set Selected`       | —  | 12 (`<< Set Selected(`) | Observed |
| `Set Name`           |  7 | —   | Observed |
| `Subset`             |  3 | yes (`Uniformity Trial.jmp`) | Observed, two forms |
| `Invert Row Selection` | 2 | — | Observed |
| `Delete Columns`     |  2 | —   | done (`delete_columns!`) |
| `Add Rows`           |  2 | —   | Observed |
| `Stack`              |  1 | yes | Observed |
| `Split`              |  0 | yes (several) | Observed |
| `Join`               |  0 | yes (7 `<< Join(`) | Observed, 3 modes |
| `Transpose`          |  0 | yes | Observed |
| `Concatenate`        |  1 | yes | Observed |
| `Summary`            |  1 | **no** (`.jmp` hits were `Summary Statistics` false positives) | Observed ×1 |
| `Missing Data Pattern` | 0 | yes | Observed ×1 |
| `Move Rows`, `Select Rows` | 1 each | — | Observed |
| `Sort`, `Update`     | **0** | **0** | **Inferred only** (dialog vocabulary) |

## 2. Script grammar

Observed (record these spellings verbatim; emit `Output Table Name` as the
canonical form):

```
nt = dt << Subset( Columns( :a, :b ), Output Table Name( "name" ) );
nt = dt << Subset( Columns, Rows, OutputTableName( "Temp" ), invisible );   // bare = current selection
st = dt << Summary( Group( :g ), Mean( :y ), Output Table Name( "name" ) );
lt = dt << Stack( columns( :c1, :c2 ), Source Label Column( "Label" ),
                  Stacked Data Column( "Data" ), Output Table( "name" ), Drop All Other Columns( 1 ) );
wt = dt << Split( Split By( :k ), Split( :v ), Group( :id ), Remaining Columns( Drop All ),
                  Sort by Column Property, Output Table( "name" ) );
tt = dt << Transpose( columns( :a, :b ), By( :g ), Label( :lab ), Output Table( "name" ) );
jt = dt << Join( With( Data Table( "other" ) ), By Matching Columns( :id = :id ),
                 Drop multiples( 1, 1 ), "Include non-matches"n( 0, 0 ),
                 Preserve main table order( 1 ), Output Table( "name" ) );
jt = dt << Join( With( other ), Cartesian Join );
jt = dt << Join( With( other ), By Row Number );
dt << Concatenate( other );   dt << Concatenate( other, "Append to first table" );
mt = dt << Missing Data Pattern( Columns( :a, :b ) );
dt << Select Where( :age > 14 & :sex == "F" );   dt << Set Selected( rows );
dt << Select Rows( rows );  dt << Invert Row Selection();
dt << Add Rows( 3 );        dt << Add Rows( {:a = 1, :b = 2} );
dt << Delete Columns( :c ); dt << Set Name( "name" ); dt << Move Rows( At Start );
Row State( r ) = Labeled State( 1 );   Selected( Row State( r ) )
```

Inferred (no sample shows the call; built from `xstr` vocabulary only):

```
dt << Sort( By( :a, :b ), Order( Ascending, Descending ), Replace Table( 0 ) );
dt << Update( With( other ), Match Columns( :id = :id ) );
```

Dialog vocabulary (Observed): Join → `Matching Columns`, `Cartesian Join`,
`By Row Number`, `Drop multiples`, `Include non-matches`, `Update`,
`Preserve main table order`; Split → `Split By`, `Split Columns`, `Group`,
`Remaining columns: Keep All / Drop All`, `Sort by Value Order`; Stack →
`Stack Columns`, `Stack By Row`, `Multiple series stack`, `Non-stacked columns`,
`Eliminate missing rows`; Summary → `Statistics`, `Include marginal
statistics`, `For quantile statistics, enter value (%)`, `Statistics column
name format`; Sort → `By`, `Ascending/Descending`, `Replace table`; common →
`Selected Rows / All Rows`, `Output table name`, `Link to original data table`,
`Suppress formula evaluation`, `Keep dialog open`.

## 3. Design (Inferred, aligned to §0)

* **Backend**: DataFrames.jl (already a dependency; no ecosystem fork).
* **Provenance**: every table-producing operation attaches
  `TableScript("Source", <script>)` to the new table's `table_scripts` —
  the exact counterpart of §0.1. Mutating operations return their statement so
  the session recorder appends it. `.jdoe` already persists `table_scripts`.
* **Row state**: new `RowStates` on `DataTable` holding `selected`, `excluded`,
  `hidden`, `labeled` (`BitVector`) **plus** `color` and `marker`
  (`Vector{UInt8}`, stored and round-tripped now, acted on by graphics later)
  so observed `Color Of( Row State() )` usage has a home. Persisted as optional
  `.jdoe` schema metadata `jdoe.row_states`; no `JDOE_FORMAT_VERSION` bump.
* **Selection semantics**: `subset_table(dt; rows = :selected)` is the default
  (the bare-`Rows` idiom); `rows = :all` or an explicit index/`BitVector`
  overrides. Selection operations never create tables.
* **Predicates**: `select_where!(dt, pred::Function; script)` — a Julia
  predicate plus the statement text, until item 3 parses predicates. Interim,
  documented.
* **Formula options** (`suppress_formula_evaluation`, `copy_formula`) are
  accepted as keywords and recorded, but only take effect once item 3 lands.

## 4. API

```julia
subset_table(dt; rows = :selected, columns = nothing, name = nothing, invisible = false)
select_where!(dt, pred; script)          set_selected!(dt, rows)
select_rows!(dt, rows); invert_selection!(dt); clear_selection!(dt)
exclude!(dt, rows; on = true)            hide!(dt, rows; on = true)
add_rows!(dt, n); add_rows!(dt, rows::AbstractVector{<:AbstractDict})
move_rows!(dt, rows; to = :start | :end | Int)   set_name!(dt, name)
concatenate(dts...; name = nothing)      concatenate!(dt, others...)
stack_table(dt, columns; source_label = "Label", stacked_data = "Data",
            drop_other_columns = true, name = nothing)
split_table(dt; split_by, split, group = nothing, remaining = :drop_all | :keep_all, name = nothing)
transpose_table(dt, columns; by = nothing, label = nothing, name = nothing)
join_tables(a, b; kind = :matching | :cartesian | :by_row_number, on = nothing,
            drop_multiples = (false, false), include_nonmatches = (false, false),
            preserve_order = true, name = nothing)
summarize(dt; group, stats::Vector{Pair{Symbol,Symbol}}, name = nothing)   # :mean => :y
missing_data_pattern(dt, columns; name = nothing)
# scope B only (Inferred grammar):
sort_table(dt, by; order = :ascending, replace = false)   update!(dt, other; on)
```

Naming verified against DataFrames 1.8 / Julia 1.13: `subset`, `unstack`,
`select`, `combine`, `innerjoin` are DataFrames exports; `stack`, `sort`,
`transpose`, `summary`, `vcat` are Base names. Exporting any of them would force
users of both packages to qualify calls, so the `_table` suffix / distinct
verbs are used. Overloading the generics was rejected because `Base.stack` and
`DataFrames.subset` semantics differ from the dialog operations.

## 5. Scope options

* **A — observed grammar (recommended)**: every operation in §2's first block
  (16 operations incl. row state). Each line is verifiable against a real
  sample. Defers only `Sort` and `Update`.
* **B — full menu**: A + `Sort` and `Update` with *Inferred* script forms,
  labelled as such in docstrings.

## 6. Tests

* Golden counts on `Import Data/Bigclass.txt` (40 rows), verified by counting
  the file: age 12:8, 13:7, 14:12, 15:7, 16:3, 17:3; sex F 18 / M 22. So
  `Select Where( :age > 14 )` → **13** selected, `:age >= 14` → 25;
  `summarize(group = :sex)` → N 18/22 with `mean(height)` per group;
  `subset_table(rows = :selected)` after that selection → 13 rows.
* Shape tests for Stack/Split/Transpose/Join on `sample_table()` and the
  `Animals` samples (species × season is a natural Split/Transpose case).
* Script-form snapshot per operation; `Source` script present on every derived
  table; `.jdoe` round-trip of row states incl. color/marker.


## 2026-11-06 desktop deletion extension

`delete_rows!(dt, rows)` accepts explicit indices (or the existing BitVector
selection convention), validates/deduplicates them, and stages a shortened
table with surviving column metadata, variables, scripts and all six row-state
fields. Formulas recalculate before committing; an error leaves the original
unchanged. With zero surviving rows, typed empty column storage and properties
are retained. The table object keeps its identity. The recorded
`Data Table( ... ) << Delete Rows( [indices] );` spelling is inferred; replay
support is still outside the implemented JSL subset.

The desktop `delete_rows` native operation selects targets using exactly one of
`rows` (explicit indices), `selected: true` (the full table selection), or `row`
(a context-clicked row: use the full selection only when that row is selected).
No-selection deletion never defaults to all rows. The response includes
`data.deleted_rows` so the UI can remap its active cell; the engine adjusts its
page offset and invalidates reports after successful deletion.
