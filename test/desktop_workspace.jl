using Test
using QingFeng
using QFData

@testset "Desktop Workspace Operations (Find/Replace, Paste, Rename, Save Report Script)" begin
    dt = DataTable("WorkspaceTest"; columns = [
        Column("Item", ["Alpha", "Beta", "alpha_2", "Gamma"]; data_type = :Character, modeling_type = :Nominal),
        Column("Val", [10.0, 20.0, 30.0, 40.0]),
    ])
    add_formula_column!(dt, "Double", ":Val * 2")
    QingFeng.SESSION[] = QingFeng.Session()
    QingFeng.SESSION[].table = dt
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))

    # 1. Whole-table Find (case-insensitive & case-sensitive, forward & backward)
    f1 = QingFeng.desktop_dispatch(Dict("op" => "find_cell", "query" => "alpha", "row" => 0, "col" => 0))
    @test f1["ok"] == true
    @test f1["data"]["found"] == true
    @test f1["data"]["row"] == 1
    @test f1["data"]["matches"] == 2

    f2 = QingFeng.desktop_dispatch(Dict("op" => "find_cell", "query" => "alpha", "row" => 1, "col" => 0))
    @test f2["ok"] == true
    @test f2["data"]["row"] == 3

    f_back = QingFeng.desktop_dispatch(Dict("op" => "find_cell", "query" => "alpha", "row" => 3, "col" => 0, "backward" => true))
    @test f_back["ok"] == true
    @test f_back["data"]["row"] == 1

    f_case = QingFeng.desktop_dispatch(Dict("op" => "find_cell", "query" => "Alpha", "match_case" => true, "row" => 0, "col" => 0))
    @test f_case["data"]["matches"] == 1

    # 2. Replace All (and skip formula columns safely)
    rep = QingFeng.desktop_dispatch(Dict("op" => "replace_cells", "query" => "alpha", "replacement" => "Delta", "replace_all" => true))
    @test rep["ok"] == true
    @test rep["data"]["replaced"] == 2
    @test column(QingFeng.SESSION[].table, :Item).data[1] == "Delta"
    @test column(QingFeng.SESSION[].table, :Item).data[3] == "Delta_2"

    # 3. Paste With Column Names (adds new column & updates values)
    tsv = "Item\tVal\tExtra\nOne\t5\t100\nTwo\t15\t200"
    p_res = QingFeng.desktop_dispatch(Dict("op" => "paste_cells", "text" => tsv, "with_column_names" => true, "row" => 1, "col" => 0))
    @test p_res["ok"] == true
    @test has_column(QingFeng.SESSION[].table, "Extra")
    @test column(QingFeng.SESSION[].table, :Val).data[1] == 5.0
    @test column(QingFeng.SESSION[].table, :Double).data[1] == 10.0  # formula refreshed!

    # 4. Rename table (Window > Set Title)
    rn = QingFeng.desktop_dispatch(Dict("op" => "rename_table", "title" => "Renamed Analysis Table"))
    @test rn["ok"] == true
    @test QingFeng.SESSION[].table.name == "Renamed Analysis Table"

    # 5. Launch analysis & Save Script to Data Table (Platform > Save Script to Data Table)
    an = QingFeng.desktop_dispatch(Dict("op" => "launch", "platform" => "Distribution", "roles" => Dict("y" => ["Val"])))
    @test an["ok"] == true
    sv = QingFeng.desktop_dispatch(Dict("op" => "save_report_script", "name" => "Dist Script"))
    @test sv["ok"] == true
    @test any(ts -> ts.name == "Dist Script" && occursin("Distribution", ts.source), QingFeng.SESSION[].table.table_scripts)

    # 6. Import text as new Data Table (Script > Edit > Import as Data)
    imp = QingFeng.desktop_dispatch(Dict("op" => "paste_cells", "text" => "A,B\n1,2\n3,4\n5,6", "replace_table" => true))
    @test imp["ok"] == true
    @test n_rows(QingFeng.SESSION[].table) == 3
    @test n_cols(QingFeng.SESSION[].table) == 2

    # 7. Custom Design Covariates, Import Multiple Files, Publish to File (HTML)
    cov = QingFeng.desktop_dispatch(Dict("op" => "custom_design_covariates"))
    @test cov["ok"] == true
    @test cov["data"]["loaded"] == true
    @test length(cov["data"]["columns"]) == 2

    mktempdir() do dir
        write(joinpath(dir, "part1.csv"), "X,Y\n1,10\n2,20\n")
        write(joinpath(dir, "part2.csv"), "X,Y\n3,30\n4,40\n")
        sc = QingFeng.desktop_dispatch(Dict("op" => "import_multiple_scan", "directory" => dir, "pattern" => "*.csv"))
        @test sc["ok"] == true
        @test sc["data"]["count"] == 2
        imf = QingFeng.desktop_dispatch(Dict("op" => "import_multiple_run", "directory" => dir, "pattern" => "*.csv",
                                         "stack_files" => true, "add_filename" => true))
        @test imf["ok"] == true
        @test imf["data"]["rows"] == 4
        @test has_column(QingFeng.SESSION[].table, "File Name")

        html_out = joinpath(dir, "published.html")
        pub = QingFeng.desktop_dispatch(Dict("op" => "publish_to_file", "path" => html_out, "title" => "Audit HTML"))
        @test pub["ok"] == true
        @test isfile(html_out)
        @test occursin("Audit HTML", read(html_out, String))

        # Tables > Query Builder (preview + full run + query history)
        gen = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]
        qb_prev = QingFeng.desktop_dispatch(Dict(
            "op" => "table_op_run",
            "kind" => "query_builder",
            "table_generation" => gen,
            "columns" => ["X", "Y"],
            "where" => ":X >= 2",
            "order_by" => "Y",
            "descending" => true,
            "limit" => 2,
            "preview_only" => true,
        ))
        @test qb_prev["ok"] == true
        @test qb_prev["data"]["preview"] == true
        @test qb_prev["data"]["total_rows"] == 2
        @test occursin("WHERE :X >= 2", qb_prev["data"]["sql"])

        qb_run = QingFeng.desktop_dispatch(Dict(
            "op" => "table_op_run",
            "kind" => "query_builder",
            "table_generation" => gen,
            "group" => ["File Name"],
            "stats" => [Dict("stat" => "mean", "column" => "Y")],
            "output_name" => "QB Summary",
            "preview_only" => false,
        ))
        @test qb_run["ok"] == true
        @test qb_run["data"]["created_table"] == true
        @test qb_run["data"]["rows"] == 2

        qh = QingFeng.desktop_dispatch(Dict("op" => "query_history", "action" => "list"))
        @test qh["ok"] == true
        @test qh["data"]["count"] >= 2

        # Help > Scripting Index + Sample Folder
        si = QingFeng.desktop_dispatch(Dict("op" => "scripting_index", "category" => "all", "query" => "distribution"))
        @test si["ok"] == true
        @test si["data"]["total"] >= 1
        sfi = QingFeng.desktop_dispatch(Dict("op" => "sample_folder_info"))
        @test sfi["ok"] == true
        @test !isempty(sfi["data"]["primary_directory"])

        # Edit > Debug Script step-by-step
        dbg = QingFeng.desktop_dispatch(Dict("op" => "debug_script_step", "source" => "a = 10; b = a + 5; Show(b);", "step" => 2))
        @test dbg["ok"] == true
        @test dbg["data"]["total"] == 3
        @test dbg["data"]["step"] == 2
        @test isempty(dbg["data"]["error"])
        @test any(v -> v["name"] == "b" && startswith(v["value"], "15"), dbg["data"]["variables"])

        # Window > Combine Windows + Move to Project
        comb_path = joinpath(dir, "combined.jrn")
        cw = QingFeng.desktop_dispatch(Dict("op" => "combine_windows", "title" => "Audit Bundle", "path" => comb_path))
        @test cw["ok"] == true
        @test isfile(comb_path)

        proj_path = joinpath(dir, "audit.qfprj")
        mp = QingFeng.desktop_dispatch(Dict("op" => "move_to_project", "path" => proj_path, "name" => "AuditProj", "action" => "add"))
        @test mp["ok"] == true
        @test isfile(proj_path)
        @test mp["data"]["tables"] >= 1
    end
end
