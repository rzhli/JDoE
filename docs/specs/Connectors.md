# Connector and integration layer (P7) — `JDoEConnectors`: text, Excel, SQLite, HDF5, Parquet, databases, automation

P7 adds the packages the reference ships around its data readers: Excel,
SQLite and HDF5 import, database connectivity for the `.jmpdc` family, an
export side for delimited text and Parquet, and the external automation API
(build plan L1 tail + L6). Delimited-text *import* already lives in
`JDoEData` (P1); this layer mirrors the reference's dialogs and script
settings, and turns every operation into recorded script so a driven session
stays replayable. Where the installed tree is silent the choice is marked
*Inferred*; the Python / R bridges are deferred by user decision
(2026-11-03, reasons below).

## 1. Evidence (Observed, from the vault)

- **Excel**: the `.xlsx` samples under `Samples/Import Data/`; the string
  table documents the open methods (Open All Sheets / Select Individual
  Worksheets / Use Excel Wizard) and the `Create Excel Workbook` export
  (multi-table worksheets, sheet-name constraints). Quirk: a sample
  (`Restaurant Tips.xlsx`, 158 rows, 1106 cells) carries no `r` attribute on
  its `<row>` / `<c>` elements — readers that key on it fail — so the file
  is repacked with the attributes inserted before parsing.
- **SQLite**: dialog vocabulary "Open SQLite Database" / "Create a SQLite
  database file from the data in the table" in the string table.
- **HDF5**: "Import HDF5 Tables" (with a 50+ pages prompt and 3-dimension /
  column-count limits); the install root ships `jmpImportHDF5.dll` /
  `hdf5.dll`; no HDF5 sample in the vault.
- **Databases**: `DataConnectors/` holds 32 `.jmpdc` connectors
  (Type=ODBC in the majority; `postgre_sql.jmpdc` = ODBC, double-quoted
  identifiers, lowercase names, `ORDER BY RANDOM() LIMIT n`; SAS and
  Snowflake are special types); the JSL `Create Database Connection` family
  is in the string table.
- **Parquet**: zero vocabulary in the installed tree — reading is left out
  entirely and writing is an *Inferred* convenience.
- **Automation**: the type library `jmp.tlb` (strings `Application`,
  `OpenDocument`, `RunJSL`, `RunJSLFile`, `GetDataTable`,
  `GetNumberOfAutomationDatatables`) and `Samples/Automation/` (VB.NET
  projects Analysis, Data Table, DOE, FitModel, ODBC, Text Import, Word
  Demo, plus `Visual CSharp Sample/JMPStarter`). The observed session:
  `myJMP = Application` -> `doc = myJMP.OpenDocument(path)` ->
  `dt = doc.GetDataTable` -> analyses through personality objects
  (`JMP.Oneway`, `JMP.DistribFit`, `JMP.FitModel`, `JMP.Partition`, ...) or
  `RunJSL(text)` / `RunJSLFile(path)` -> table edits (`SetCellVal`,
  `NewColumn`, `SetColumnType`, `SelectRows`, `SaveAs`) -> `myJMP.Quit`.
  Also `JMP.AUTODB`, `CreateTextImportObject`, `CreateDOECustom`. The
  embedded Python 3.13 (`jmp_python.exe`, `python313.dll`) and `jsite.py`
  back the (deferred) Python bridge.

## 2. Decisions (Inferred unless noted)

- **Packages** (user decision 2026-11-03): XLSX.jl, SQLite.jl, HDF5.jl,
  Parquet2.jl, DBInterface with **ODBC.jl** for the ODBC family and
  **Postgres.jl** for PostgreSQL (LibPQ.jl rejected — poorly maintained).
  `JDoEConnectors` (uuid `...1008`) depends on `JDoECore`, `JDoEData`,
  `JDoEPlatforms` and `JDoEScript`: the automation model drives platforms
  and the script interpreter, so this layer sits above them.
- **Parquet export only** (user decision 2026-11-03).
- **Python / R deferred** (user decision 2026-11-03): the local Python is
  3.14.9 without numpy/pandas; R is not installed. The bridges
  (PythonCall.jl / RCall.jl) resume in a later pass.
- **Excel semantics**: blank cells read as `missing`; Excel numerics are
  Float64, so round trips compare by value; sheet names on write are
  truncated to 31 characters, `[ ] : * ? / \` replaced with `_`, and
  deduplicated.
- **SQLite**: parameters use `?`; NULL becomes `missing`; `read_sqlite`
  defaults to the first table; type map TEXT / INTEGER / REAL.
- **HDF5** (*Inferred*): a 1-D dataset becomes one column, a 2-D dataset
  rows × columns; unnamed columns are `Column j`; one dataset per read.
- **Databases**: one connection per session —
  `db_connect(:postgres, libpq_string; user, password)` or
  `db_connect(:odbc, dsn; user, password)`. Postgres.jl speaks the v3
  extended protocol with `$n` placeholders, ODBC.jl expects `?`; the writer
  picks per driver. `db_tables` reads `information_schema`; identifiers are
  double-quoted. Tests: the PostgreSQL testset runs live against the locally
  installed server (`JDOE_TEST_POSTGRES_DSN`, default
  `host=127.0.0.1;port=5432;user=postgres;password=postgres;dbname=postgres`),
  ODBC is compile-checked only (no drivers/DSNs on this machine).
- **Automation**: the COM transport is Windows-only and is not replicated;
  the object model is the same design in Julia — an `Application` owns the
  open documents and one scripting environment. `open_document` picks a
  reader by extension (`.xlsx` / `.xlsm`, `.sqlite` / `.sqlite3` / `.db`,
  `.h5` / `.hdf5`, else the `JDoEData` reader for `.jdoe` and delimited
  text), makes the table current and records `dt = Open( ... );`. `run_jsl`
  returns the last statement value and records every report it produced, so
  `export_script` reproduces a driven session; `launch_platform` is the
  `IAutoAnalysis` counterpart. `visible` is accepted for parity and has no
  effect. A small RPC for cross-process driving is deferred.

## 3. API

- Delimited text export: `write_csv(dt, path; end_of_field = ",", headers = true, end_of_line = "\n", missing = "")`
  (mirrors `Export Settings( End Of Field( ... ), Export Table Headers( ... ) )`).
- Excel: `read_excel(path; sheet = 1, headers = true, column_names = nothing)`;
  `write_excel(dt, path; sheet_name = nothing)` and
  `write_excel(path, tables; sheet_names = nothing)` for multi-table workbooks.
- SQLite: `list_sqlite_tables(path)`, `read_sqlite(path; table = nothing)`,
  `write_sqlite(dt, path; table = "", replace = false)`.
- HDF5: `hdf5_datasets(path)`, `read_hdf5(path; dataset = nothing, column_names = nothing)`.
- Parquet: `save_parquet(dt, path)`.
- Databases: `db_connect(kind, spec; user, password)`, `db_close(conn)`,
  `db_tables(conn)`, `db_readtable(conn, sql; name = "Query")`,
  `db_write_table(conn, dt, name; replace = false)`.
- Automation: `Application()`; `open_document(app, path)` returns an
  `AppDocument`; `n_documents`, `documents`, `get_document`,
  `current_document`, `set_current_document!`, `close_document!`;
  `get_data_table` (document and application), `get_cell`, `set_cell!`,
  `add_column!` plus `column` / `column_names` / `n_rows` / `n_cols`
  methods on `AppDocument`; `save_as(doc, path)` (the extension picks the
  writer); `run_jsl`, `run_jsl_file`,
  `launch_platform(app, name; roles, options)`, `export_script`, `quit!`.

## 4. Tests

`packages/JDoEConnectors/test/runtests.jl` — 101 assertions. Reference
`.xlsx` samples read (vault-guarded) and Excel / SQLite / HDF5 / Parquet
round-trip synthetic fixtures (values compared with `isequal`, `missing`
included). PostgreSQL runs live when the local server is reachable and the
testset drops its own table afterwards; the ODBC path is compile-checked.
The automation testset drives a whole session: open → edit cells and add a
column → `run_jsl` arithmetic and recorded-report replay → `launch_platform`
→ `save_as` round trips (`.jdoe`, `.csv`, `.xlsx` via extension dispatch) →
multi-document switching → `export_script` → `quit!`.

## 5. Deferred

- Python interop (`PythonCall.jl`) and R interop (`RCall.jl`) — user
  decision 2026-11-03 (environment reasons above).
- The COM transport and the small RPC for the automation API.
- A read-only `.jmp` importer (build-plan U1: feasible, not scheduled).
- Snowflake / SAS connector specifics beyond the ODBC path.
