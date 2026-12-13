using Test
using JDoE
using JDoECore
using JDoEData
import JDoEScript
import JDoEConnectors
import JlrsCore

dispatch(op; kwargs...) = JDoE.desktop_dispatch(
    JDoE._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

# Keep the user's recent files and UI preferences untouched, including when
# this file is included by a wider test runner.
withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "egui desktop bridge" begin
        # The repository's jlrs checkout may be newer than a cached General
        # registry. Catch an incompatible Julia companion before FFI startup.
        rust_source = read(joinpath(@__DIR__, "..", "julia依赖包", "jlrs", "crates", "jlrs", "src", "lib.rs"), String)
        rust_api = match(r"pub const JLRS_API_VERSION: isize = (\d+);", rust_source)
        @test rust_api !== nothing
        @test JlrsCore.JLRS_API_VERSION == parse(Int, rust_api.captures[1])
        JDoE.SESSION[] = Session()
        JDoE._desktop_clear_report!()

        @testset "protocol and error containment" begin
            init = dispatch("init")
            @test init["ok"]
            snapshot = init["snapshot"]
            @test !snapshot["loaded"]
            @test snapshot["page"]["rows"] == []
            @test !isempty(snapshot["platforms"])
            @test !isempty(snapshot["samples"])
            for text in ("{", nothing, Any[], 1, Dict(), Dict("op" => 1), "{\"op\":\"init\"}")
                response = JDoE.desktop_dispatch(text)
                @test !response["ok"]
                @test !isempty(response["error"])
            end
            @test !dispatch("eval"; source = "error(1)")["ok"]
            @test !dispatch("page"; offset = -1)["ok"]
            @test !dispatch("page"; offset = 1.5)["ok"]
            @test !dispatch("page"; offset = true)["ok"]
            @test !dispatch("page"; limit = 501)["ok"]
            @test !dispatch("save"; path = joinpath(mktempdir(), "empty.jdoe"))["ok"]
            @test !dispatch("open"; path = "/no/such/desktop-table.csv")["ok"]
            @test dispatch("refresh")["ok"]
        end

        @testset "table creation, editing and paging" begin
            created = dispatch("new")
            @test created["ok"]
            @test created["snapshot"]["title"] == "Untitled"
            @test created["snapshot"]["page"]["total"] == 0
            @test created["snapshot"]["page"]["columns"] == ["Column 1"]
            @test created["snapshot"]["columns"][1]["type"] == "Numeric"
            @test created["snapshot"]["columns"][1]["modeling"] == "Continuous"
            @test dispatch("rename_column"; old = "Column 1", new = "Yield, %")["ok"]
            @test dispatch("new_column"; name = "批次", type = "Character")["ok"]
            @test !dispatch("new_column"; name = "Yield, %")["ok"]
            @test !dispatch("new_column"; name = "bad", type = "Expression")["ok"]
            @test dispatch("add_rows"; count = 6)["snapshot"]["page"]["total"] == 6
            for row in 1:6
                @test dispatch("set_cell"; row, column = "Yield, %", value = string(10 + row))["ok"]
                @test dispatch("set_cell"; row, column = "批次", value = isodd(row) ? "A" : "B")["ok"]
            end
            page = dispatch("page"; offset = 2, limit = 2)["snapshot"]["page"]
            @test page["offset"] == 2
            @test page["total"] == 6
            @test page["rows"] == [["13.0", "A"], ["14.0", "B"]]
            @test !dispatch("set_cell"; row = 3, column = "Yield, %", value = "bad")["ok"]
            @test dispatch("refresh")["snapshot"]["page"]["rows"][1][1] == "13.0"
            @test !dispatch("set_cell"; row = 3, column = "Yield, %", value = 4)["ok"]
            @test !dispatch("set_cell"; row = 0, column = "Yield, %", value = "4")["ok"]
            @test dispatch("column_stats"; column = "Yield, %")["data"]["kind"] == "continuous"
            @test !dispatch("column_stats"; column = "missing")["ok"]
            @test dispatch("refresh")["snapshot"]["table_generation"] == created["snapshot"]["table_generation"]
        end

        @testset "roles, reports, plot cache and invalidation" begin
            roles = Dict("y" => ["Yield, %"])
            result = dispatch("launch"; platform = "Distribution", roles)
            @test result["ok"]
            snapshot = result["snapshot"]
            @test snapshot["report"]["ok"]
            @test snapshot["report"]["platform"] == "Distribution"
            @test occursin("Yield, %", snapshot["report_text"])
            @test occursin("Mean", snapshot["report_text"])
            @test snapshot["plot_error"] == ""
            @test !isempty(snapshot["plot_paths"])
            @test all(path -> isfile(path[8:end]), snapshot["plot_paths"])
            cached = copy(snapshot["plot_paths"])
            @test dispatch("refresh")["snapshot"]["plot_paths"] == cached
            @test dispatch("page"; offset = 0)["snapshot"]["plot_paths"] == cached
            selected = dispatch("row_state"; kind = "select", row = 1, on = true)
            @test selected["snapshot"]["rows_panel"]["selected"] == 1
            @test selected["snapshot"]["page"]["states"][1] == "S"
            @test selected["snapshot"]["plot_paths"] == cached
            @test !dispatch("launch"; platform = "NoSuchPlatform", roles)["ok"]
            @test !dispatch("launch"; platform = "Distribution", roles = Dict("y" => "Yield, %"))["ok"]
            @test !dispatch("launch"; platform = "Distribution", roles = Dict("y" => ["missing"]))["ok"]
            @test !dispatch("launch"; platform = "Distribution", roles = Dict("y" => ["Yield, %", "Yield, %"]))["ok"]
            @test !dispatch("launch"; platform = "Distribution", roles = Dict("unknown" => []))["ok"]
            @test !dispatch("launch"; platform = "FitYbyX", roles = Dict("y" => ["Yield, %"]))["ok"]
            @test !dispatch("launch"; platform = "Correlation", roles = Dict("y" => ["批次"]))["ok"]
            @test !dispatch("launch"; platform = "Distribution", roles = Dict("x" => ["批次"]))["ok"]
            changed = dispatch("set_cell"; row = 1, column = "Yield, %", value = "20")
            @test changed["ok"]
            @test !changed["snapshot"]["report"]["ok"]
            @test isempty(changed["snapshot"]["plot_paths"])
            @test dispatch("rows_action"; action = "toggle_exclude")["snapshot"]["rows_panel"]["excluded"] == 1
            @test !dispatch("row_state"; kind = "select", row = 1, on = "true")["ok"]
            @test dispatch("rows_action"; action = "clear_select")["ok"]
        end

        @testset "files, column operations and scripts" begin
            @test dispatch("rename_column"; old = "批次", new = "Lot, Name")["ok"]
            @test dispatch("cycle_modeling_type"; column = "Lot, Name")["ok"]
            @test dispatch("sort_rows"; column = "Yield, %", descending = true)["snapshot"]["page"]["rows"][1][1] == "20.0"
            @test dispatch("delete_columns"; columns = ["Lot, Name"])["snapshot"]["page"]["columns"] == ["Yield, %"]
            @test !dispatch("delete_columns"; columns = "Yield, %")["ok"]
            dir = mktempdir()
            path = joinpath(dir, "desktop.jdoe")
            @test dispatch("save"; path)["ok"]
            @test isfile(path)
            @test dispatch("sample")["snapshot"]["page"]["total"] == 8
            reopened = dispatch("open"; path)
            @test reopened["ok"]
            @test reopened["snapshot"]["page"]["total"] == 6
            @test dispatch("refresh")["snapshot"]["recent_files"][1] == path
            @test dispatch("run_script"; source = ":Name( \"Yield, %\" )[1] = 42;")["snapshot"]["page"]["rows"][1][1] == "42.0"
            table = JDoE.SESSION[].table
            push!(table.table_scripts, TableScript("Change", ":Name( \"Yield, %\" )[1] = 45;"))
            @test dispatch("run_table_script"; name = "Change")["snapshot"]["page"]["rows"][1][1] == "45.0"
            @test !dispatch("run_table_script"; name = "missing")["ok"]
            @test !dispatch("run_script"; source = "Unknown Function();")["ok"]
            @test dispatch("new")["snapshot"]["script"] == JDoEScript.to_script(JDoEScript.ScriptRecorder(String[]))
        end

        @testset "close active document" begin
            @test dispatch("sample")["snapshot"]["loaded"]
            @test dispatch("page"; offset = 2)["snapshot"]["page"]["offset"] == 2
            closed = dispatch("close")
            @test closed["ok"]
            @test !closed["snapshot"]["loaded"]
            @test closed["snapshot"]["title"] == ""
            @test closed["snapshot"]["page"]["offset"] == 0
            @test closed["snapshot"]["script"] == JDoEScript.to_script(JDoEScript.ScriptRecorder(String[]))
            @test !closed["snapshot"]["report"]["ok"]
            @test isempty(closed["snapshot"]["plot_paths"])
        end

        @testset "localized new table and table identities" begin
            before = dispatch("refresh")["snapshot"]["table_generation"]
            fresh = dispatch("new"; title = "无标题", column = "第 1 列")
            @test fresh["ok"]
            @test fresh["snapshot"]["title"] == "无标题"
            @test fresh["snapshot"]["page"]["columns"] == ["第 1 列"]
            @test fresh["snapshot"]["page"]["total"] == 0
            generation = fresh["snapshot"]["table_generation"]
            @test generation != before
            @test dispatch("add_rows"; count = 1)["ok"]
            @test dispatch("set_cell"; row = 1, column = "第 1 列", value = "3.5")["snapshot"]["page"]["rows"] == [["3.5"]]
            @test dispatch("refresh")["snapshot"]["table_generation"] == generation
            @test !dispatch("new"; title = "")["ok"]
            @test dispatch("refresh")["snapshot"]["table_generation"] == generation
            scripted = dispatch("run_script"; source = "dt = Sample Data();")
            @test scripted["ok"]
            @test scripted["snapshot"]["table_generation"] != generation
            closed = dispatch("close")
            @test closed["snapshot"]["table_generation"] != scripted["snapshot"]["table_generation"]
            @test dispatch("close")["snapshot"]["table_generation"] == closed["snapshot"]["table_generation"]
        end

        @testset "blank-cell input grows rows only after validation" begin
            dispatch("page"; offset = 0, limit = 100)
            fresh = dispatch("new"; title = "Entry", column = "Value")
            generation = fresh["snapshot"]["table_generation"]
            before_script = fresh["snapshot"]["script"]
            for kwargs in ((grow = false, value = "12.5"), (grow = true, value = "bad"), (grow = "yes", value = "12.5"))
                rejected = dispatch("set_cell"; row = 1, column = "Value", kwargs...)
                @test !rejected["ok"]
                @test rejected["snapshot"]["page"]["total"] == 0
                @test rejected["snapshot"]["script"] == before_script
            end
            entered = dispatch("set_cell"; row = 1, column = "Value", value = "12.5", grow = true)
            @test entered["ok"]
            @test entered["snapshot"]["page"]["rows"] == [["12.5"]]
            @test entered["snapshot"]["rows_panel"]["rows"] == 1
            @test entered["snapshot"]["table_generation"] == generation
            @test occursin("Add Rows( 1 )", entered["snapshot"]["script"])
            @test dispatch("new_column"; name = "Label", type = "Character")["ok"]
            entered = dispatch("set_cell"; row = 3, column = "Label", value = "批次 A", grow = true)
            @test entered["ok"]
            @test entered["snapshot"]["page"]["rows"] == [["12.5", ""], ["", ""], ["", "批次 A"]]
            @test entered["snapshot"]["table_generation"] == generation
            native = joinpath(mktempdir(), "entry.jdoe")
            @test dispatch("save"; path = native)["ok"]
            @test dispatch("close")["ok"]
            @test dispatch("open"; path = native)["snapshot"]["page"]["rows"] == entered["snapshot"]["page"]["rows"]
            rejected = dispatch("set_cell"; row = 8, column = "Value", value = "bad", grow = true)
            @test !rejected["ok"]
            @test rejected["snapshot"]["page"]["total"] == 3
            @test !dispatch("set_cell"; row = 4, column = "Missing Column", value = "3", grow = true)["ok"]
            @test dispatch("refresh")["snapshot"]["page"]["total"] == 3
            @test dispatch("page"; offset = 0, limit = 2)["ok"]
            far = dispatch("set_cell"; row = 5, column = "Value", value = "6.25", grow = true)
            @test far["ok"]
            @test far["snapshot"]["page"]["offset"] == 4
            @test far["snapshot"]["page"]["rows"] == [["6.25", ""]]
            @test dispatch("page"; offset = 0, limit = 100)["ok"]
        end

        @testset "export formats and rejected extensions" begin
            dispatch("sample")
            dir = mktempdir()
            native = joinpath(dir, "saved.jdoe")
            @test dispatch("save"; path = native)["ok"]
            @test dispatch("open"; path = native)["ok"]
            table = JDoE.SESSION[].table
            source = JDoE.SESSION[].source
            script = copy(JDoE.SESSION[].script)
            before = dispatch("refresh")["snapshot"]
            for ext in (".jdoe", ".csv", ".tsv", ".txt", ".xlsx", ".xlsm", ".parquet")
                path = joinpath(dir, "export" * ext)
                exported = dispatch("export"; path)
                @test exported["ok"]
                @test isfile(path) && filesize(path) > 0
                @test JDoE.SESSION[].table === table
                @test JDoE.SESSION[].source == source
                @test JDoE.SESSION[].script == script
                @test exported["snapshot"]["table_generation"] == before["table_generation"]
                if ext == ".jdoe"
                    @test table_preview(load_table(path)).rows == table_preview(table).rows
                elseif ext in (".csv", ".tsv", ".txt")
                    @test table_preview(read_table(path)).rows == table_preview(table).rows
                elseif ext in (".xlsx", ".xlsm")
                    imported = JDoEConnectors.read_excel(path)
                    @test column_names(imported) == column_names(table)
                    # Excel numeric cells need not preserve Julia's integer
                    # display type; compare the actual values, including NULLs.
                    @test all(isequal(column(imported, name).data, column(table, name).data)
                              for name in column_names(table))
                else
                    dataset = JDoEConnectors.Parquet2.Dataset(path)
                    @test length(JDoEConnectors.Tables.columntable(dataset).Yield) == n_rows(table)
                end
            end
            for ext in (".jmp", ".h5", ".sqlite", ".unknown"), op in ("save", "export")
                path = joinpath(dir, "untouched" * ext)
                write(path, "existing file")
                result = dispatch(op; path)
                @test !result["ok"]
                @test occursin("Unsupported output format", result["error"])
                @test read(path, String) == "existing file"
            end
            absent = joinpath(dir, "no-output.jmp")
            @test !dispatch("save"; path = absent)["ok"]
            @test !isfile(absent)
            @test JDoE.SESSION[].source == source
        end

        @testset "revert saved native table" begin
            dispatch("sample")
            dir = mktempdir()
            native = joinpath(dir, "saved.jdoe")
            @test dispatch("save"; path = native)["ok"]
            @test dispatch("set_cell"; row = 1, column = "Yield", value = "91.5")["ok"]
            report = dispatch("launch"; platform = "Distribution", roles = Dict("y" => ["Yield"]))
            @test report["ok"]
            @test report["snapshot"]["report"]["ok"]
            before = dispatch("page"; offset = 2)["snapshot"]
            table = JDoE.SESSION[].table
            bad = joinpath(dir, "broken.jdoe")
            write(bad, "not an Arrow table")
            for path in (joinpath(dir, "missing.jdoe"), bad, joinpath(dir, "saved.csv"))
                rejected = dispatch("revert"; path)
                @test !rejected["ok"]
                @test JDoE.SESSION[].table === table
                @test rejected["snapshot"]["table_generation"] == before["table_generation"]
                @test rejected["snapshot"]["page"]["offset"] == 2
                @test rejected["snapshot"]["plot_paths"] == before["plot_paths"]
            end
            reverted = dispatch("revert"; path = native)
            @test reverted["ok"]
            @test reverted["snapshot"]["page"]["rows"][1][2] == "41.2"
            @test reverted["snapshot"]["page"]["offset"] == 0
            @test reverted["snapshot"]["table_generation"] != before["table_generation"]
            @test !reverted["snapshot"]["report"]["ok"]
            @test isempty(reverted["snapshot"]["plot_paths"])
            @test JDoE.SESSION[].source == native
        end

        @testset "local SQLite table selection" begin
            dir = mktempdir()
            path = joinpath(dir, "tables.sqlite")
            name = "测量 \"A\"; --"
            rows = DataTable(name; columns = [Column("value", [1.5, missing, 3.5]), Column("group", ["a", "b", "c"])])
            JDoEConnectors.write_sqlite(rows, path; table = name)
            JDoEConnectors.write_sqlite(sample_table(), path; table = "Other")
            bytes = read(path)
            before = dispatch("page"; offset = 2)["snapshot"]
            table = JDoE.SESSION[].table
            listed = dispatch("database_tables"; path)
            @test listed["ok"]
            @test listed["data"]["path"] == path
            @test listed["data"]["tables"] == sort(["Other", name])
            @test listed["snapshot"]["table_generation"] == before["table_generation"]
            @test JDoE.SESSION[].table === table
            missing_path = joinpath(dir, "absent.sqlite")
            @test !dispatch("database_tables"; path = missing_path)["ok"]
            @test !isfile(missing_path)
            @test !dispatch("database_open"; path, table = "not a table")["ok"]
            @test JDoE.SESSION[].table === table
            @test read(path) == bytes
            opened = dispatch("database_open"; path, table = name)
            @test opened["ok"]
            @test opened["snapshot"]["title"] == name
            @test opened["snapshot"]["page"]["total"] == 3
            @test opened["snapshot"]["page"]["offset"] == 0
            @test opened["snapshot"]["table_generation"] != before["table_generation"]
            @test opened["snapshot"]["page"]["rows"][2] == ["", "b"]
            @test !opened["snapshot"]["report"]["ok"]
            @test JDoE.SESSION[].table.metadata["source_table"] == name
            @test read(path) == bytes
        end

        @testset "explicit Julia scripts in independent modules" begin
            before = dispatch("refresh")["snapshot"]["table_generation"]
            script = dispatch("run_julia_script"; source = "println(\"hello\"); println(stderr, \"warning\"); 6 * 7")
            @test script["ok"]
            @test script["data"]["output"] == "hello\nwarning\n"
            @test script["data"]["result"] == "42"
            @test script["snapshot"]["table_generation"] == before
            @test dispatch("run_julia_script"; source = "private_script_marker = 7")["data"]["result"] == "7"
            @test !isdefined(Main, :private_script_marker)
            isolated = dispatch("run_julia_script"; source = "println(@isdefined(private_script_marker))")
            @test isolated["data"]["output"] == "false\n"
            failed = dispatch("run_julia_script"; source = "println(\"before error\"); error(\"script failure\")")
            @test !failed["ok"]
            @test occursin("script failure", failed["error"])
            @test failed["data"]["output"] == "before error\n"
            @test dispatch("run_julia_script"; source = "2 + 3")["data"]["result"] == "5"
            independent = dispatch("run_julia_script"; source = "using JDoEData; DataTable(\"Independent\")")
            @test independent["ok"]
            @test occursin("Independent", independent["data"]["result"])
            @test independent["snapshot"]["table_generation"] == before
            changed = dispatch("run_julia_script"; source = "using JDoE; JDoE.jdoe_use_sample(); nothing")
            @test changed["ok"]
            @test changed["snapshot"]["table_generation"] != before
            @test !dispatch("run_julia_script"; source = 42)["ok"]
        end
        @testset "batch column growth and row deletion" begin
            initial = dispatch("new")
            @test dispatch("ensure_columns"; count = 2)["ok"]
            @test dispatch("set_cell"; row = 5, column = "Column 1", value = "11", grow = true)["ok"]
            table = JDoE.SESSION[].table
            grown = dispatch("ensure_columns"; count = 8)
            @test grown["ok"]
            @test length(grown["snapshot"]["columns"]) == 8
            @test n_rows(table) == 5
            @test table["Column 1"][5] == 11
            @test all(all(ismissing, c.data) for c in table.columns[2:end])
            @test grown["snapshot"]["table_generation"] == initial["snapshot"]["table_generation"]
            @test dispatch("ensure_columns"; count = 8)["ok"]
            @test dispatch("ensure_columns"; count = 3)["ok"]
            @test n_cols(table) == 8
            for kwargs in ((count = 0,), (count = true,), (count = 3.5,), (count = 9, locale = "bad"))
                @test !dispatch("ensure_columns"; kwargs...)["ok"]
                @test n_cols(table) == 8
            end
            @test dispatch("rename_column"; old = "Column 1", new = "Column 9")["ok"]
            @test dispatch("ensure_columns"; count = 10)["ok"]
            @test column_names(table)[9:10] == ["Column 10", "Column 11"]
            @test dispatch("ensure_columns"; count = 11, locale = "zh-CN")["ok"]
            @test column_names(table)[11] == "第 11 列"

            for r in 1:5
                @test dispatch("set_cell"; row = r, column = "Column 9", value = string(r))["ok"]
            end
            select_rows!(table, [2, 4])
            hide!(table, [5]); label!(table, [3])
            # Right-clicking an unselected row leaves other selected rows intact.
            one = dispatch("delete_rows"; row = 1)
            @test one["ok"] && one["data"]["deleted_rows"] == [1]
            @test table["Column 9"] == [2, 3, 4, 5]
            @test selected_rows(table) == [1, 3]
            # Right-clicking a selected row deletes the complete selection.
            multiple = dispatch("delete_rows"; row = 3)
            @test multiple["ok"] && multiple["data"]["deleted_rows"] == [1, 3]
            @test table["Column 9"] == [3, 5]
            @test hidden_rows(table) == [2] && labeled_rows(table) == [1]
            @test multiple["snapshot"]["table_generation"] == initial["snapshot"]["table_generation"]
            @test occursin("Delete Rows", multiple["snapshot"]["script"])
            for kwargs in ((selected = true,), (rows = Int[],), (rows = [1, 8],), (rows = [true],),
                           (rows = [1.5],), (row = 0,), (selected = false,), (row = 1, selected = true))
                @test !dispatch("delete_rows"; kwargs...)["ok"]
                @test table["Column 9"] == [3, 5]
            end
            path = joinpath(mktempdir(), "deleted.jdoe")
            @test dispatch("save"; path)["ok"]
            @test dispatch("open"; path)["ok"]
            @test JDoE.SESSION[].table["Column 9"] == [3, 5]
            @test dispatch("delete_rows"; rows = [1, 2])["snapshot"]["page"]["total"] == 0
            @test dispatch("set_cell"; row = 3, column = "Column 9", value = "77", grow = true)["ok"]

            @test dispatch("new")["ok"]
            @test dispatch("add_rows"; count = 205)["ok"]
            @test dispatch("page"; offset = 200, limit = 100)["ok"]
            select_rows!(JDoE.SESSION[].table, [1, 201, 202, 203, 204, 205])
            result = dispatch("delete_rows"; selected = true)
            @test result["ok"]
            @test result["data"]["deleted_rows"] == [1, 201, 202, 203, 204, 205]
            @test result["snapshot"]["page"]["total"] == 199
            @test result["snapshot"]["page"]["offset"] == 100
            @test length(result["snapshot"]["page"]["rows"]) == 99
        end
    end
end
