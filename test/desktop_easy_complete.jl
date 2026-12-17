using Test, QingFeng, QFData, QFCore, QFStats, QFScript, LinearAlgebra

complete_call(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kwargs)...)))
function complete_ok(op; kwargs...)
    result = complete_call(op; kwargs...)
    result["ok"] || error(result["error"])
    return get(result, "data", nothing)
end

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Bayesian D objective and sparse interaction design" begin
        facs = [continuous_factor("X$i", -1, 1) for i in 1:2]
        terms = main_effects_model(2)
        aliases = [interaction(1,2)]
        rows = [[-1.,-1.], [-1.,1.], [1.,-1.], [1.,1.]]
        X, _ = model_matrix(rows, facs, vcat(terms, aliases))
        prior = Diagonal([0.,0.,0.,1.])
        @test QFStats._bayesian_logdet(X, prior) ≈ log(320.)
        @test QFStats._bayesian_logdet(ones(4,4), prior) == -Inf
        design = custom_design(facs, terms; runs=4, criterion=:bayesian_d, alias_terms=aliases, starts=2, seed=37)
        DX, _ = model_matrix(design.rows, facs, vcat(terms,aliases))
        @test QFStats._bayesian_logdet(DX, prior) ≈ log(320.)
        @test design.rows == custom_design(facs, terms; runs=4, criterion=:bayesian_d, alias_terms=aliases, starts=2, seed=37).rows
        @test occursin("Make Bayesian D-Optimal Design", design.script)
        replay_report = last(run_script(design.script; table=design.table))
        replay = replay_report.input[:table]
        @test replay isa DataTable
        @test replay["X1"] == design.table["X1"] && replay["X2"] == design.table["X2"]
        factors = [Dict("name"=>"X$i", "kind"=>"continuous", "low"=>-1, "high"=>1) for i in 1:5]
        responses = [Dict("name"=>"Y", "goal"=>"maximize")]
        p = complete_ok("easy_doe_preview"; factors, responses, model="partial_interactions", runs=12, starts=2, seed=37)
        @test p["parameters"] == 6
        full, _ = model_matrix(QingFeng._EASY_DESIGN[].result.rows, QingFeng._EASY_DESIGN[].result.factors, interactions_model(5))
        @test size(full) == (12,16)
        @test rank(full[:,1:6]) == 6
        @test !complete_call("easy_doe_preview"; factors, responses, model="partial_interactions", runs=6)["ok"]
    end

    @testset "Interaction selection, prediction and exact design reload" begin
        complete_ok("new")
        active = QingFeng.SESSION[].table
        factors = [Dict("name"=>"X$i", "kind"=>"continuous", "low"=>-1, "high"=>1, "units"=>"u") for i in 1:3]
        responses = [Dict("name"=>"Y", "goal"=>"maximize", "lower"=>"0", "upper"=>"100", "importance"=>"2", "detection_lower"=>"-10", "detection_upper"=>"110", "units"=>"kg")]
        p = complete_ok("easy_doe_preview"; factors, responses, model="partial_interactions", runs=24, starts=2, seed=37)
        id = p["preview_id"]
        complete_ok("easy_doe_data"; preview_id=id)
        saved = QingFeng._EASY_DESIGN[]; data = QingFeng._EASY_DATA[]
        for (i,x) in enumerate(saved.result.rows)
            y = 10 + 2x[1] - 3x[2] + 0.5x[3] + 8x[1]*x[2] + 0.01sin(i)
            complete_ok("easy_doe_set_cell"; preview_id=id, row=i, column="Y", value=string(y))
        end
        data.table.row_states.excluded[1] = true
        column(data.table,"Y").data[1] = 1e8 # Must not influence selection or fit.
        column(data.table,"Y").data[2] = missing
        a = complete_ok("easy_doe_analyze"; preview_id=id, response="Y")
        @test a["metrics"]["n"] == 22
        @test a["rows"] == collect(3:24)
        @test length(a["selection"]) >= 2
        @test a["selection"][2]["term"] == "X1*X2"
        @test "X1" in a["terms"] && "X2" in a["terms"] && "X3" in a["terms"]
        @test a["selection"][2]["bic"] < a["selection"][1]["bic"]
        prediction = complete_ok("easy_doe_predict"; preview_id=id, response="Y", settings=Dict("X1"=>1,"X2"=>1,"X3"=>0))
        @test prediction["prediction"] ≈ 17 atol=0.03
        @test data.fits["Y"].df_error >= 2
        @test occursin("BIC", a["report_text"])
        fit_replay = last(run_script(join(data.reports["Y"].script, "\n"); table=data.table))
        @test fit_replay isa AnalysisReport
        # Save via the normal export route, then load from the definition menu.
        complete_ok("easy_doe_export"; preview_id=id)
        export_table = QingFeng.SESSION[].table
        path = joinpath(mktempdir(),"design.qf")
        complete_ok("save"; path)
        loaded = complete_ok("easy_doe_load_design"; path)
        @test QingFeng.SESSION[].table === export_table
        @test loaded["definition"]["model"] == "partial_interactions"
        @test loaded["definition"]["responses"] == responses
        @test loaded["preview"]["rows"] == p["rows"]
        @test isequal(column(QingFeng._EASY_DATA[].table,"Y").data, column(data.table,"Y").data)
        @test QingFeng._EASY_DATA[].table.row_states.excluded[1]
        id = loaded["preview"]["preview_id"]
        after = complete_ok("easy_doe_analyze"; preview_id=id, response="Y")
        @test after["estimates"] ≈ a["estimates"]
        @test after["selection"] == a["selection"]
        old_saved = QingFeng._EASY_DESIGN[]; old_data = QingFeng._EASY_DATA[]
        broken = load_table(path); column(broken,"X1").data[1] = 999
        badpath = joinpath(dirname(path),"broken.qf"); save_table(broken,badpath)
        @test !complete_call("easy_doe_load_design"; path=badpath)["ok"]
        @test QingFeng._EASY_DESIGN[] === old_saved && QingFeng._EASY_DATA[] === old_data
        # Template round trips preserve blank strings, limits, units and levels.
        for part in ("responses", "factors")
            template = joinpath(dirname(path), part*".qf")
            complete_ok("easy_doe_definition_save"; path=template, part, responses, factors)
            restored = complete_ok("easy_doe_definition_load"; path=template, part, responses, factors)
            @test restored[part] == (part == "responses" ? responses : factors)
            @test !complete_call("easy_doe_definition_load"; path=template, part=part=="responses" ? "factors" : "responses", responses, factors)["ok"]
            @test complete_ok("easy_doe_definition_load"; path, part, responses, factors)[part] == restored[part]
        end
        @test QingFeng.SESSION[].table === export_table
        @test !complete_call("easy_doe_definition_save"; path=joinpath(dirname(path),"empty.qf"), part="responses", responses=[])["ok"]
        # No measured error degrees of freedom: reject without cached predictions.
        column(QingFeng._EASY_DATA[].table,"Y").data[7:end] .= missing
        @test !complete_call("easy_doe_analyze"; preview_id=id, response="Y")["ok"]
    end

    @testset "Categorical interactions enter as complete contrast groups" begin
        factors = [Dict("name"=>"X", "kind"=>"continuous", "low"=>-1, "high"=>1),
            Dict("name"=>"C", "kind"=>"categorical", "levels"=>["a","b","c"]),
            Dict("name"=>"D", "kind"=>"discrete_numeric", "levels"=>["1","3","7"])]
        responses = [Dict("name"=>"Y", "goal"=>"maximize")]
        p = complete_ok("easy_doe_preview"; factors, responses, model="partial_interactions", runs=36, starts=2, seed=81)
        id = p["preview_id"]; complete_ok("easy_doe_data"; preview_id=id)
        saved = QingFeng._EASY_DESIGN[]; data = QingFeng._EASY_DATA[]
        for (i,x) in enumerate(saved.result.rows)
            y = 5 + x[1] + x[2] + x[3] + x[1]*[8.,-5.,-3.][Int(x[2])] + 0.01sin(i)
            complete_ok("easy_doe_set_cell"; preview_id=id, row=i, column="Y", value=string(y))
        end
        chosen, path = QingFeng._easy_selected_terms(saved,data,"Y")
        @test any(t->t.factors == [1,2], chosen)
        a = complete_ok("easy_doe_analyze"; preview_id=id,response="Y")
        @test length(filter(s->occursin("X*C[",s), a["terms"])) == 2
        predict = complete_ok("easy_doe_predict"; preview_id=id,response="Y",settings=Dict("X"=>1,"C"=>"a","D"=>"3"))
        @test predict["prediction"] ≈ 17 atol=0.05
        complete_ok("easy_doe_export"; preview_id=id)
        file = joinpath(mktempdir(),"mixed.qf"); complete_ok("save"; path=file)
        loaded = complete_ok("easy_doe_load_design"; path=file)
        @test loaded["preview"]["rows"] == p["rows"]
        @test complete_ok("easy_doe_analyze"; preview_id=loaded["preview"]["preview_id"],response="Y")["estimates"] ≈ a["estimates"]
    end
end
