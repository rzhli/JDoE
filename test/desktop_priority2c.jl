@testset "Priority 2C: FitModel Stepwise/Manova, Analyze +10 platforms, DOE Taguchi & BIBD" begin
    dt = DataTable("P2C"; columns = [
        Column("X1", Float64[1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0]),
        Column("X2", Float64[2.0, 1.0, 4.0, 3.0, 6.0, 5.0, 8.0, 7.0, 10.0, 9.0, 12.0, 11.0]),
        Column("Noise", Float64[0.5, -0.3, 0.8, -0.1, 0.2, -0.7, 0.4, -0.2, 0.6, -0.4, 0.1, -0.5]),
        Column("Y1", Float64[3.2, 5.1, 7.3, 9.0, 11.2, 13.1, 15.0, 17.2, 19.1, 21.0, 23.3, 25.1];
               properties = ColumnProperty[SpecLimits(lsl = 0.0, target = 14.0, usl = 28.0)]),
        Column("Y2", Float64[5.1, 4.8, 9.2, 8.7, 13.5, 12.8, 17.4, 16.9, 21.3, 20.8, 25.2, 24.9]),
        Column("Y3", Float64[3.4, 5.0, 7.1, 8.9, 11.0, 13.3, 14.8, 17.0, 19.3, 20.9, 23.1, 25.4]),
        Column("Cat1", String["A", "A", "A", "A", "B", "B", "B", "B", "C", "C", "C", "C"]),
        Column("Cat2", String["Hi", "Hi", "Lo", "Lo", "Hi", "Hi", "Lo", "Lo", "Hi", "Lo", "Hi", "Lo"]),
    ])

    @testset "FitModel Stepwise and Manova personalities" begin
        QingFeng.SESSION[] = Session(deepcopy(dt), "P2C", String[])
        gen = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))["snapshot"]["table_generation"]
        r_sw = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "stepwise", "y" => ["Y1"],
            "effects" => [["X1"], ["X2"], ["Noise"]],
            "direction" => "mixed", "criterion" => "pvalue", "p_enter" => 0.25, "p_leave" => 0.10,
            "save_setup" => false,
        ))
        @test r_sw["ok"] && occursin("Stepwise Fit", r_sw["snapshot"]["report_text"])

        r_mv = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "manova", "y" => ["Y1", "Y2"],
            "effects" => [["X1"], ["Cat1"]], "save_setup" => false,
        ))
        @test r_mv["ok"] && occursin("Wilks", r_mv["snapshot"]["report_text"])
    end

    @testset "Analyze +10 standard platforms" begin
        QingFeng.SESSION[] = Session(deepcopy(dt), "P2C", String[])
        cases = [
            ("ResponseScreening", Dict("y" => ["Y1", "Y2"], "x" => ["X1", "X2", "Noise"]), Dict(), true),
            ("PredictorScreening", Dict("y" => ["Y1"], "x" => ["X1", "X2", "Noise"]), Dict("trees" => "15"), true),
            ("ExplorePatterns", Dict("y" => ["Cat1", "Y1"]), Dict(), false),
            ("ProcessScreening", Dict("y" => ["Y1", "Y2", "Y3"]), Dict(), true),
            ("ManageLimits", Dict("y" => ["Y1", "Y2"]), Dict(), false),
            ("NormalMixtures", Dict("y" => ["Y1", "Y2"]), Dict("nclusters" => "2"), true),
            ("ClusterVariables", Dict("y" => ["X1", "X2", "Y1", "Y2", "Y3"]), Dict("nclusters" => "2"), false),
            ("ItemAnalysis", Dict("y" => ["Y1", "Y2", "Y3"]), Dict(), true),
            ("MultipleCorrespondence", Dict("y" => ["Cat1", "Cat2"]), Dict(), true),
            ("Categorical", Dict("y" => ["Cat1"], "x" => ["Cat2"]), Dict(), true),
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

    @testset "DOE Taguchi Arrays and BIBD" begin
        f3 = [Dict("name" => "A", "low" => -1.0, "high" => 1.0),
              Dict("name" => "B", "low" => -1.0, "high" => 1.0),
              Dict("name" => "C", "low" => -1.0, "high" => 1.0)]
        for arr in ("L4", "L8", "L9", "L12", "L16", "L27")
            pv = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "classical_doe_preview", "kind" => "taguchi", "array" => arr, "factors" => f3,
            ))
            @test pv["ok"] && pv["data"]["rows"] > 0
        end
        mk_t = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "classical_doe_table"))
        @test mk_t["ok"] && mk_t["data"]["created_table"]

        pv_b = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "classical_doe_preview", "kind" => "bibd", "treatments" => 5, "block_size" => 3, "seed" => "42",
        ))
        @test pv_b["ok"] && pv_b["data"]["rows"] == 30  # C(5,3)=10 blocks * 3
        mk_b = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "classical_doe_table"))
        @test mk_b["ok"] && n_rows(QingFeng.SESSION[].table) == 30
    end
end
