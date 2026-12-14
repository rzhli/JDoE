using Test
using JDoEData
using JDoEConnectors

function _wizard_replace_sheet(source, target, xml)
    Z = JDoEConnectors.ZipArchives
    reader = Z.ZipReader(read(source))
    io = IOBuffer()
    writer = Z.ZipWriter(io)
    for name in Z.zip_names(reader)
        endswith(name, "/") && continue
        data = name == "xl/worksheets/sheet1.xml" ? codeunits(xml) : Z.zip_readentry(reader, name)
        Z.zip_newfile(writer, name)
        write(writer, data isa Tuple ? first(data) : data)
    end
    close(writer)
    write(target, take!(io))
    target
end

@testset "Excel import wizard" begin
    mktempdir() do dir
        @testset "workbook: values, storage types, missing responses, trailing empty columns" begin
            synth_base = joinpath(dir, "synth_base.xlsx")
            write_excel(synth_base, [DataTable("Bioprocess_D14"; columns = [Column("x", [1.0])])])
            synth_xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
              <dimension ref="A1:H5"/>
              <sheetData>
                <row r="1">
                  <c r="A1" t="inlineStr"><is><t>Block</t></is></c>
                  <c r="B1" t="inlineStr"><is><t>Bioreactor</t></is></c>
                  <c r="C1" t="inlineStr"><is><t>T1</t></is></c>
                  <c r="D1" t="inlineStr"><is><t>Titer</t></is></c>
                  <c r="E1" t="inlineStr"><is><t>HMW</t></is></c>
                </row>
                <row r="2">
                  <c r="A2" t="inlineStr"><is><t>1</t></is></c>
                  <c r="B2" t="inlineStr"><is><t>BR1</t></is></c>
                  <c r="C2"><v>-1</v></c>
                  <c r="D2"><v>4.25</v></c>
                  <c r="E2"><v>1.8</v></c>
                </row>
                <row r="3">
                  <c r="A3" t="inlineStr"><is><t>1</t></is></c>
                  <c r="B3" t="inlineStr"><is><t>BR2</t></is></c>
                  <c r="C3"><v>0</v></c>
                  <c r="D3"><v>5.1</v></c>
                </row>
                <row r="4">
                  <c r="A4" t="inlineStr"><is><t>2</t></is></c>
                  <c r="B4" t="inlineStr"><is><t>BR3</t></is></c>
                  <c r="C4"><v>1</v></c>
                  <c r="D4"><v>6.0</v></c>
                  <c r="E4"><v>2.1</v></c>
                </row>
                <row r="5">
                  <c r="A5" t="inlineStr"><is><t>2</t></is></c>
                  <c r="B5" t="inlineStr"><is><t>BR4</t></is></c>
                  <c r="C5"><v>1</v></c>
                  <c r="D5"><v>5.8</v></c>
                </row>
              </sheetData>
            </worksheet>
            """
            source = _wizard_replace_sheet(synth_base, joinpath(dir, "synthetic-d14.xlsx"), synth_xml)
            @test isfile(source)
            @test excel_sheet_names(source) == ["Bioprocess_D14"]
            table = read_excel_import(source, Dict())
            legacy = read_excel(source)
            @test (n_rows(table), n_cols(table)) == (4, 5)
            @test table.name == "Bioprocess_D14"
            @test column_names(table) == column_names(legacy)[1:5]
            for name in column_names(table)
                @test isequal(column(table, name).data, column(legacy, name).data)
            end
            @test column(table, "Block").modeling_type == :Nominal
            @test column(table, "Bioreactor").modeling_type == :Nominal
            @test column(table, "Block").data_type == :Character
            @test column(table, "T1").modeling_type == :Continuous
            @test column(table, "Titer").data[1] == 4.25
            @test column(table, "T1").data[1] == -1.0
            @test count(ismissing, column(table, "HMW").data) == 2
            meta = table.metadata["excel_import"]
            @test meta["source_rows"] == collect(2:5)
            @test meta["source_columns"] == collect(1:5)
            @test meta["suppressed_empty_columns"] == collect(6:8)
            @test meta["source_column_letters"][end] == "E"
            @test n_cols(read_excel_import(source, Dict("column_end" => 5))) == 5
            @test n_cols(read_excel_import(source, Dict("suppress_empty_columns" => false))) == 8
            # Prepared data is a detached snapshot; changing settings does not
            # reopen the workbook or modify values returned by earlier imports.
            detached_path = joinpath(dir, "detached.xlsx")
            cp(source, detached_path)
            prepared = prepare_excel_import(detached_path)
            rm(detached_path)
            expanded = read_excel_import(prepared, Dict("suppress_empty_columns"=>false))
            repeated = read_excel_import(prepared, Dict())
            @test n_cols(expanded) == 8 && n_cols(repeated) == 5
            @test all(isequal(a.data, b.data) for (a,b) in zip(table.columns, repeated.columns))
            repeated.columns[1].data[1] = "Edited"
            @test read_excel_import(prepared, Dict()).columns[1].data[1] == "1"
            saved = joinpath(dir, "imported.jdoe")
            save_table(table, saved)
            restored = load_table(saved)
            @test restored.metadata["excel_import"]["source_rows"] == meta["source_rows"]
            @test restored.metadata["excel_import"]["settings"] == meta["settings"]
        end

        base = joinpath(dir, "base.xlsx")
        write_excel(base, [DataTable("Layout"; columns = [Column("x", [1.0])]),
                          DataTable("Other"; columns = [Column("Response", [42.0, 43.0])])])
        xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <dimension ref="A1:H12"/>
          <cols><col min="5" max="5" hidden="1" width="8"/></cols>
          <sheetData>
            <row r="1"><c r="A1" t="inlineStr"><is><t>Run</t></is></c><c r="B1" t="inlineStr"><is><t>Factors</t></is></c><c r="D1" t="inlineStr"><is><t>Awaiting response</t></is></c><c r="E1" t="inlineStr"><is><t>Hidden</t></is></c><c r="G1" t="inlineStr"><is><t>Run</t></is></c><c r="H1" t="inlineStr"><is><t>Unit</t></is></c></row>
            <row r="2"><c r="B2" t="inlineStr"><is><t>Temperature</t></is></c><c r="C2" t="inlineStr"><is><t>Feed</t></is></c><c r="H2" t="inlineStr"><is><t>Unit</t></is></c></row>
            <row r="3"><c r="A3" t="inlineStr"><is><t>batch-1</t></is></c><c r="B3"><v>1</v></c><c r="C3"><v>0.5</v></c><c r="E3"><v>999</v></c><c r="G3" t="inlineStr"><is><t>id1</t></is></c><c r="H3" t="inlineStr"><is><t>mg</t></is></c></row>
            <row r="4" hidden="1"><c r="B4"><v>2</v></c><c r="C4"><v>0.6</v></c><c r="G4" t="inlineStr"><is><t>id2</t></is></c></row>
            <row r="6"><c r="B6"><v>3</v></c><c r="C6"><v>0</v></c><c r="G6" t="inlineStr"><is><t>id3</t></is></c></row>
            <row r="8"><c r="B8"><v>4</v></c><c r="C8"><f>2+2</f><v>4</v></c><c r="H8" t="e"><v>#N/A</v></c></row>
            <row r="10"><c r="E10"><v>1000</v></c></row>
            <row r="12"><c r="H12" s="0"/></row>
          </sheetData>
          <mergeCells count="3"><mergeCell ref="A1:A2"/><mergeCell ref="B1:C1"/><mergeCell ref="A3:A5"/></mergeCells>
        </worksheet>
        """
        source = _wizard_replace_sheet(base, joinpath(dir, "layout.xlsx"), xml)
        setup = Dict{String,Any}("header_rows" => 2, "data_start" => 3)
        @testset "sparse rows, merged cells, multirow headings, hidden cells" begin
            @test excel_sheet_names(source) == ["Layout", "Other"]
            table = read_excel_import(source, setup)
            @test (n_rows(table), n_cols(table)) == (5, 6)
            @test column_names(table) == ["Run", "Factors / Temperature", "Factors / Feed", "Awaiting response", "Run (2)", "Unit"]
            @test isequal(column(table, "Run").data, ["batch-1", "batch-1", missing, missing, missing])
            @test isequal(column(table, "Factors / Temperature").data, [1.0, missing, 3.0, missing, 4.0])
            @test isequal(column(table, "Factors / Feed").data, [0.5, missing, 0.0, missing, 4.0])
            @test all(ismissing, column(table, "Awaiting response").data)
            @test column(table, "Unit").data[end] == "#N/A"
            meta = table.metadata["excel_import"]
            @test meta["source_rows"] == [3, 5, 6, 7, 8]
            @test meta["source_columns"] == [1, 2, 3, 4, 7, 8]
            @test meta["skipped_hidden_rows"] == [4]
            @test meta["skipped_hidden_columns"] == [5]
            @test meta["suppressed_empty_columns"] == [6]
            @test meta["source_headers"][5] == "Run"
            @test n_rows(read_excel_import(source, Dict(); sheet = "Other")) == 2
            @test column(read_excel_import(source, Dict(); sheet = 2), "Response").data == [42.0, 43.0]
            no_merge = read_excel_import(source, merge(setup, Dict("replicate_merged" => false)))
            @test ismissing(column(no_merge, "Run").data[2])
            @test column_names(no_merge)[3] == "Feed"
            all_rows = read_excel_import(source, merge(setup, Dict("skip_hidden_rows" => false)))
            @test all_rows.metadata["excel_import"]["source_rows"] == collect(3:8)
            @test column(all_rows, "Factors / Temperature").data[2] == 2
            all_cols = read_excel_import(source, merge(setup, Dict("skip_hidden_columns" => false)))
            @test n_cols(all_cols) == 7
            @test all_cols.metadata["excel_import"]["source_rows"][end] == 10
            @test column(all_cols, "Hidden").data[end] == 1000
            keep_empty = read_excel_import(source, merge(setup, Dict("suppress_empty_columns" => false)))
            @test n_cols(keep_empty) == 7
            @test all(ismissing, column(keep_empty, "Column 6").data)
        end
        @testset "explicit bounds and headerless import retain Excel coordinates" begin
            cropped = read_excel_import(source, merge(setup, Dict("data_start" => 6, "data_end" => 7, "data_column" => 2, "column_end" => 4)))
            @test (n_rows(cropped), n_cols(cropped)) == (2, 3)
            @test cropped.metadata["excel_import"]["source_rows"] == [6, 7]
            @test cropped.metadata["excel_import"]["source_columns"] == [2, 3, 4]
            @test cropped.metadata["excel_import"]["range"] == "B6:D7"
            @test isequal(column(cropped, "Factors / Feed").data, [0.0, missing])
            headerless = read_excel_import(source, Dict(:headers => false, :data_start => 6, :data_end => 8, :data_column => 2, :column_end => 3))
            @test column_names(headerless) == ["Column 2", "Column 3"]
            @test n_rows(headerless) == 3
            single = read_excel_import(source, merge(setup, Dict("data_start" => 5, "data_end" => 5, "data_column" => 1, "column_end" => 1)))
            @test column(single, "Run").data == ["batch-1"]
        end
        @testset "invalid setup and data ranges fail before any table is returned" begin
            for changes in [Dict("headers" => 1), Dict("data_start" => 2.0), Dict("data_column" => 0),
                            Dict("header_rows" => 0), Dict("data_end" => -1), Dict("column_end" => 16_385),
                            Dict("data_end" => 1_048_577), Dict("header_start" => 1_048_576, "header_rows" => 2),
                            Dict("data_start" => 2), Dict("data_start" => 8, "data_end" => 6),
                            Dict("data_column" => 4, "column_end" => 2), Dict("unrecognized" => true),
                            Dict("data_end" => 13), Dict("column_end" => 9), Dict("data_start" => 13),
                            Dict("data_start" => 7, "data_end" => 7), Dict("data_column" => 5, "column_end" => 5)]
                @test_throws ArgumentError read_excel_import(source, merge(setup, changes))
            end
            @test_throws ArgumentError read_excel_import(source, Dict(:headers => false, "headers" => true))
            for sheet in (0, 3, true, "missing", 1.0)
                @test_throws ArgumentError read_excel_import(source, setup; sheet)
            end
            too_large = replace(xml, "A1:H12" => "A1:XFD1048576")
            big = _wizard_replace_sheet(base, joinpath(dir, "large.xlsx"), too_large)
            @test_throws ArgumentError read_excel_import(big, merge(setup, Dict("data_end" => 1_048_576)))
        end
        @testset "missing XML row and cell references retain legacy compatibility" begin
            simple = """<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="A1:B3"/><sheetData><row><c t="inlineStr"><is><t>x</t></is></c><c t="inlineStr"><is><t>y</t></is></c></row><row><c><v>1</v></c><c><v>2</v></c></row><row><c><v>3</v></c><c><v>4</v></c></row></sheetData></worksheet>"""
            missing_refs = _wizard_replace_sheet(base, joinpath(dir, "missing_refs.xlsx"), simple)
            table = read_excel_import(missing_refs, Dict())
            @test (n_rows(table), n_cols(table)) == (2, 2)
            @test column(table, "x").data == [1.0, 3.0]
            @test table.metadata["excel_import"]["source_rows"] == [2, 3]
        end
    end
end
