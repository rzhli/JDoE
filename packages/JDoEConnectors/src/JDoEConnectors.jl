"""
    JDoEConnectors

Connector and integration layer (P7): file connectors (delimited text,
Excel, SQLite, HDF5, Parquet) plus the database clients chosen 2026-11-03
(`ODBC.jl` for the ODBC family, `Postgres.jl` for PostgreSQL), and the
external automation API (a headless `Application` object model in place of
the reference's COM `IApplication`; the Python / R bridges are deferred).
Connectors speak
`JDoEData.DataTable` and mirror the reference's dialogs and script settings
(see `docs/specs/Connectors.md`).
"""
module JDoEConnectors

using JDoECore
using JDoEData
using JDoEPlatforms
using JDoEScript
using XLSX
using ZipArchives
using PrecompileTools: @setup_workload, @compile_workload
import SQLite, DBInterface, Tables, HDF5, Parquet2, Postgres, ODBC

include("text.jl")
include("excel.jl")
include("excel_import.jl")
include("sqlite.jl")
include("hdf5.jl")
include("parquet.jl")
include("db.jl")
include("automation.jl")
include("precompile.jl")

export write_csv, read_excel, write_excel, excel_sheet_names, read_excel_import, prepare_excel_import,
       list_sqlite_tables, read_sqlite, write_sqlite,
       hdf5_datasets, read_hdf5,
       save_parquet,
       db_connect, db_close, db_tables, db_readtable, db_write_table,
       Application, AppDocument, open_document, close_document!, documents,
       get_document, n_documents, current_document, set_current_document!,
       get_data_table, get_cell, set_cell!, save_as,
       run_jsl, run_jsl_file, launch_platform, export_script, quit!,
       column, column_names, n_rows, n_cols, add_column!

end # module
