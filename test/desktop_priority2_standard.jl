@testset "Priority 2B: Tables +3 (Update/Compare/Anonymize) & Analyze +7 standard platforms" begin
    mktempdir() do dir
        dt = DataTable("P2B"; columns = [
            Column("ID", Int64[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]),
            Column("Part", String["P1", "P1", "P1", "P1", "P2", "P2", "P2", "P2", "P3", "P3", "P3", "P3"]),
            Column("Op", String["A", "A", "B", "B", "A", "A", "B", "B", "A", "A", "B", "B"]),
            Column("X", Float64[1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0]),
            Column("Y", Float64[2.1, 2.3, 2.2, 2.4, 5.0, 5.2, 5.1, 5.3, 8.8, 9.1, 8.9, 9.2]),
            Column("OutY", Union{Missing,Float64}[10.0, 10.2, 9.8, 10.1, 10.3, 9.9, 10.0, 10.2, missing, 10.1, 9.9, 45.0]),
            Column("Series", Float64[10.0, 11.2, 12.1, 11.8, 13.0, 13.5, 14.2, 13.9, 15.1, 15.8, 16.0, 16.7]),
        ])
        upd = DataTable("Upd"; columns = [
            Column("ID", Int64[1, 2, 3]),
            Column("Y", Float64[99.0, 98.0, 97.0]),
            Column("AddedCol", String["u1", "u2", "u3"]),
        ])
        upd_path = joinpath(dir, "upd.qf")
        save_table(upd, upd_path)

        @testset "Tables Update, Compare, Anonymize" begin
            QingFeng.SESSION[] = Session(deepcopy(dt), "P2B", String[])
            gen = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))["snapshot"]["table_generation"]
            r_u = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "update", "table_generation" => gen,
                "other_path" => upd_path, "on" => [Dict("left" => "ID", "right" => "ID")], "ignore_missing" => true,
            ))
            @test r_u["ok"] && !r_u["data"]["created_table"]
            @test QingFeng.SESSION[].table[:Y][1] == 99.0 && has_column(QingFeng.SESSION[].table, "AddedCol")

            QingFeng.SESSION[] = Session(deepcopy(dt), "P2B", String[])
            gen = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))["snapshot"]["table_generation"]
            r_c = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "compare", "table_generation" => gen,
                "other_path" => upd_path,
            ))
            @test r_c["ok"] && r_c["data"]["created_table"] && r_c["data"]["rows"] > 0

            QingFeng.SESSION[] = Session(deepcopy(dt), "P2B", String[])
            gen = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))["snapshot"]["table_generation"]
            r_a = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "anonymize", "table_generation" => gen,
                "columns" => ["Part", "Y"], "seed" => "7",
            ))
            @test r_a["ok"] && r_a["data"]["created_table"]
            @test QingFeng.SESSION[].table[:Part][1] == "Level_1"
        end

        @testset "Analyze +7 Standard Platforms" begin
            QingFeng.SESSION[] = Session(deepcopy(dt), "P2B", String[])
            cases = [
                ("Tabulate", Dict("y" => ["Y"], "x" => ["Part"], "group" => ["Op"]), Dict("stat" => "mean"), false),
                ("ExploreOutliers", Dict("y" => ["OutY", "Y"]), Dict("tail_quantile" => "0.1", "q" => "3"), true),
                ("ExploreMissingValues", Dict("y" => ["OutY", "Part", "Y"]), Dict(), true),
                ("MSA", Dict("y" => ["Y"], "x" => ["Part"], "group" => ["Op"]), Dict(), true),
                ("VariabilityGauge", Dict("y" => ["Y"], "x" => ["Part", "Op"]), Dict(), true),
                ("TimeSeries", Dict("y" => ["Series"]), Dict("horizon" => "6"), true),
                ("FitCurve", Dict("y" => ["Y"], "x" => ["X"]), Dict(), true),
            ]
            for (plat, roles, opts, has_plot) in cases
                r = QingFeng.desktop_dispatch(Dict{String,Any}(
                    "op" => "launch", "platform" => plat, "roles" => roles, "options" => opts,
                ))
                r["ok"] || println("FAILED $plat: ", r["error"])
                @test r["ok"]
                has_plot && @test !isempty(r["snapshot"]["plot_paths"])
            end
        end
    end
end
