using Test, QingFeng, QFData, QFCore
using QFScript, QFPlatforms

easy_call(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kwargs)...)))

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Easy DOE isolated design, measured data, analysis and prediction" begin
        easy_call("new")
        original = QingFeng.SESSION[].table
        factors = [Dict("name" => "温度", "kind" => "continuous", "low" => -1, "high" => 1)]
        responses = [Dict("name" => "产量", "goal" => "maximize"), Dict("name" => "杂质", "goal" => "minimize")]
        spec = easy_call("easy_doe_spec"; factors, responses)
        @test spec["ok"]
        @test spec["data"]["models"][1]["parameters"] == 2
        @test spec["data"]["models"][1]["recommended_runs"] == 4
        @test !easy_call("easy_doe_spec"; factors, responses = [])["ok"]
        @test !easy_call("easy_doe_preview"; factors, responses, model = "unsupported", runs = 4)["ok"]
        @test !easy_call("easy_doe_preview"; factors, responses, runs = 2)["ok"]
        preview = easy_call("easy_doe_preview"; factors, responses, model = "main", runs = 6, starts = 2, seed = 31)
        @test preview["ok"]
        id = preview["data"]["preview_id"]
        @test original === QingFeng.SESSION[].table
        # A separate Custom Design must not invalidate the Easy DOE preview.
        @test easy_call("custom_design_preview"; factors, responses, runs = 4, starts = 2)["ok"]
        data = easy_call("easy_doe_data"; preview_id = id)
        @test data["ok"]
        @test data["data"]["columns"] == ["产量", "杂质", "温度"]
        @test all(row -> row[1] == row[2] == "", data["data"]["rows"])
        @test !easy_call("easy_doe_analyze"; preview_id = id, response = "产量")["ok"]
        @test !easy_call("easy_doe_set_cell"; preview_id = id, row = 1, column = "温度", value = "3")["ok"]
        @test !easy_call("easy_doe_set_cell"; preview_id = id, row = 1, column = "产量", value = "NaN")["ok"]
        @test !easy_call("easy_doe_data"; preview_id = id + 1)["ok"]
        xs = parse.(Float64, last.(data["data"]["rows"]))
        # Orthogonal within-endpoint noise makes the exact fit 10 + 2*x.
        seen = Dict(-1.0 => 0, 1.0 => 0)
        ys = Float64[]
        for (i, x) in enumerate(xs)
            seen[x] += 1
            y = 10 + 2x + [-0.25, 0, 0.25][seen[x]]
            push!(ys, y)
            @test easy_call("easy_doe_set_cell"; preview_id = id, row = i, column = "产量", value = string(y))["ok"]
        end
        analysis = easy_call("easy_doe_analyze"; preview_id = id, response = "产量")
        @test analysis["ok"]
        @test analysis["data"]["metrics"]["n"] == 6
        @test analysis["data"]["estimates"] ≈ [10, 2]
        @test occursin("Analysis of Variance", analysis["data"]["report_text"])
        prediction = easy_call("easy_doe_predict"; preview_id = id, response = "产量", settings = Dict("温度" => "0.5"))
        @test prediction["ok"]
        @test prediction["data"]["prediction"] ≈ 11
        @test prediction["data"]["lower"] < 11 < prediction["data"]["upper"]
        @test !easy_call("easy_doe_predict"; preview_id = id, response = "产量", settings = Dict("温度" => 2))["ok"]
        @test original === QingFeng.SESSION[].table
        @test easy_call("easy_doe_export"; preview_id = id)["ok"]
        @test QingFeng.SESSION[].table !== original
        @test QingFeng.SESSION[].table !== QingFeng._EASY_DATA[].table
        @test column(QingFeng.SESSION[].table, "产量").data == ys
        path = joinpath(mktempdir(), "easy.qf")
        @test easy_call("save"; path)["ok"]
        @test easy_call("open"; path)["ok"]
        @test column(QingFeng.SESSION[].table, "产量").data == ys
        @test QingFeng.SESSION[].table.metadata["easy_doe_spec"]["model"] == "main"
        @test haskey(QingFeng.SESSION[].table.metadata["easy_doe_reports"], "产量")
        @test any(s -> s.name == "Fit 产量", QingFeng.SESSION[].table.table_scripts)
        @test easy_call("easy_doe_load_responses"; preview_id = id)["ok"]
        active_x = column(QingFeng.SESSION[].table, "温度").data
        previous_x = active_x[1]
        active_x[1] = 0
        @test !easy_call("easy_doe_load_responses"; preview_id = id)["ok"]
        @test column(QingFeng._EASY_DATA[].table, "产量").data == ys
        active_x[1] = previous_x
        # Editing responses invalidates analysis and cannot mutate an exported table.
        @test easy_call("easy_doe_set_cell"; preview_id = id, row = 1, column = "产量", value = "")["ok"]
        @test !easy_call("easy_doe_predict"; preview_id = id, response = "产量", settings = Dict("温度" => 0))["ok"]
        @test column(QingFeng.SESSION[].table, "产量").data == ys
    end
    @testset "Easy DOE mixed factors and response surface" begin
        factors = [Dict("name" => "X1", "kind" => "continuous", "low" => -1, "high" => 1),
            Dict("name" => "X2", "kind" => "continuous", "low" => -1, "high" => 1),
            Dict("name" => "X3", "kind" => "categorical", "levels" => ["L1", "L2", "L3"]),
            Dict("name" => "X4", "kind" => "categorical", "levels" => ["L1", "L2"])]
        responses = [Dict("name" => "Y", "goal" => "maximize")]
        spec = easy_call("easy_doe_spec"; factors, responses)
        @test spec["ok"]
        @test getindex.(spec["data"]["models"], "parameters") == [6, 6, 15, 17]
        p = easy_call("easy_doe_preview"; factors, responses, model = "main", runs = 12, starts = 2)
        @test p["ok"]
        @test p["data"]["parameters"] == 6
        @test length(p["data"]["rows"]) == 12
        # Numeric discrete levels are nominal model effects, including prediction.
        discrete = [Dict("name" => "Dose", "kind" => "discrete_numeric", "levels" => ["1", "3", "7"])]
        p = easy_call("easy_doe_preview"; factors = discrete, responses, runs = 6, starts = 2)
        @test p["ok"]
        id = p["data"]["preview_id"]
        d = easy_call("easy_doe_data"; preview_id = id)
        @test modeling_type(column(QingFeng._EASY_DATA[].table, "Dose")) == :Nominal
        for (i, row) in enumerate(d["data"]["rows"])
            y = 2parse(Float64, row[2]) + 0.1i
            @test easy_call("easy_doe_set_cell"; preview_id = id, row = i, column = "Y", value = string(y))["ok"]
        end
        @test easy_call("easy_doe_analyze"; preview_id = id, response = "Y")["ok"]
        @test easy_call("easy_doe_predict"; preview_id = id, response = "Y", settings = Dict("Dose" => "3"))["ok"]
        @test !easy_call("easy_doe_predict"; preview_id = id, response = "Y", settings = Dict("Dose" => "2"))["ok"]
        p = easy_call("easy_doe_preview"; factors = factors[1:1], responses, model = "rsm", runs = 8, starts = 2)
        @test p["ok"]
        @test p["data"]["parameters"] == 3
    end
    @testset "quoted model scripts remain reproducible on repeated replay" begin
        dt = DataTable("quoted"; columns = [Column("A*B", [-1., -1., 1., 1.]), Column("Y", [1., 2., 5., 6.])])
        rep = run_platform(:FitModel, dt, RoleSpec(y = :Y); effects = [":\"A*B\"n"])
        for _ in 1:2
            results = run_script(join(rep.script, "\n"); table = dt)
            replay = last(results)
            @test render_text(replay) == render_text(rep)
            rep = replay
        end
    end
end
