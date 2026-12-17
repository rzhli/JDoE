using Test, QingFeng, QFData, QFStats

edit_call(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kwargs)...)))
function edit_ok(op; kwargs...)
    reply = edit_call(op; kwargs...)
    reply["ok"] || error(reply["error"])
    return get(reply, "data", nothing)
end

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Editable Easy DOE design stays consistent through fitting and saving" begin
        edit_ok("new")
        original = QingFeng.SESSION[].table
        factors = [Dict("name" => "温度", "kind" => "continuous", "low" => 10, "high" => 20)]
        responses = [Dict("name" => "Y", "goal" => "maximize")]
        preview = edit_ok("easy_doe_preview"; factors, responses, runs=6, starts=2)
        id = preview["preview_id"]
        updated = edit_ok("easy_doe_set_design_cell"; preview_id=id, row=1, column="温度", value="12.5")
        @test updated["preview"]["rows"][1] == ["12.5"]
        @test updated["data"]["rows"][1] == ["", "12.5"]
        @test QingFeng._EASY_DESIGN[].result.rows[1] == [-0.5]
        @test column(QingFeng._EASY_DESIGN[].result.table, "温度").data[1] == 12.5
        @test column(QingFeng._EASY_DATA[].table, "Pattern").data[1] == "-0.5"
        @test updated["preview"]["diagnostics"]["d_efficiency"] != preview["diagnostics"]["d_efficiency"]
        @test QingFeng.SESSION[].table === original
        for (i, row) in enumerate(updated["data"]["rows"])
            x = parse(Float64, row[2])
            edit_ok("easy_doe_set_cell"; preview_id=id, row=i, column="Y", value=string(2 + 3x + 0.1i))
        end
        edit_ok("easy_doe_analyze"; preview_id=id, response="Y")
        ys = copy(column(QingFeng._EASY_DATA[].table, "Y").data)
        updated = edit_ok("easy_doe_set_design_cell"; preview_id=id, row=2, column="温度", value="17.5")
        @test column(QingFeng._EASY_DATA[].table, "Y").data == ys
        @test isempty(QingFeng._EASY_DATA[].fits) && isempty(QingFeng._EASY_DATA[].reports)
        @test !edit_call("easy_doe_predict"; preview_id=id, response="Y", settings=Dict("温度"=>15))["ok"]
        fitted = edit_ok("easy_doe_analyze"; preview_id=id, response="Y")
        xs = column(QingFeng._EASY_DATA[].table, "温度").data
        @test fitted["estimates"] ≈ hcat(ones(6), xs) \ ys
        saved, data = QingFeng._EASY_DESIGN[], QingFeng._EASY_DATA[]
        for args in [(row=1, column="温度", value=v) for v in ("", ".", "NaN", "Inf", "text", "21")]
            @test !edit_call("easy_doe_set_design_cell"; preview_id=id, args...)["ok"]
            @test QingFeng._EASY_DESIGN[] === saved && QingFeng._EASY_DATA[] === data
        end
        for args in ((row=0, column="温度", value="15"), (row=7, column="温度", value="15"), (row=1, column="Y", value="15"))
            @test !edit_call("easy_doe_set_design_cell"; preview_id=id, args...)["ok"]
        end
        @test !edit_call("easy_doe_set_design_cell"; preview_id=id+1, row=1, column="温度", value="15")["ok"]
        edit_ok("easy_doe_export"; preview_id=id)
        path = joinpath(mktempdir(), "edited.qf")
        edit_ok("save"; path)
        loaded = edit_ok("easy_doe_load_design"; path)
        @test loaded["preview"]["rows"] == updated["preview"]["rows"]
        @test column(QingFeng._EASY_DATA[].table, "Y").data == ys
        id = loaded["preview"]["preview_id"]
        for row in 1:6
            updated = edit_ok("easy_doe_set_design_cell"; preview_id=id, row, column="温度", value="15")
        end
        @test !updated["preview"]["estimable"]
        @test isempty(updated["preview"]["diagnostics"])
        @test !edit_call("easy_doe_analyze"; preview_id=id, response="Y")["ok"]
        edit_ok("easy_doe_export"; preview_id=id)
        edit_ok("save"; path)
        loaded = edit_ok("easy_doe_load_design"; path)
        @test !loaded["preview"]["estimable"]
        id = loaded["preview"]["preview_id"]
        fixed = edit_ok("easy_doe_set_design_cell"; preview_id=id, row=1, column="温度", value="10")
        @test fixed["preview"]["estimable"]
        @test column(QingFeng._EASY_DATA[].table, "Y").data == ys
    end
    @testset "Design edits validate categorical and discrete levels" begin
        factors = [Dict("name"=>"C", "kind"=>"categorical", "levels"=>["甲", "乙"]),
            Dict("name"=>"D", "kind"=>"discrete_numeric", "levels"=>["1", "3", "7"])]
        responses = [Dict("name"=>"Y", "goal"=>"maximize")]
        p = edit_ok("easy_doe_preview"; factors, responses, runs=12, starts=2)
        id = p["preview_id"]
        edit_ok("easy_doe_set_design_cell"; preview_id=id, row=1, column="C", value="乙")
        result = edit_ok("easy_doe_set_design_cell"; preview_id=id, row=1, column="D", value="7.0")
        @test result["preview"]["rows"][1] == ["乙", "7.0"]
        @test QingFeng._EASY_DESIGN[].result.rows[1] == [2., 3.]
        @test !edit_call("easy_doe_set_design_cell"; preview_id=id, row=1, column="C", value="丙")["ok"]
        @test !edit_call("easy_doe_set_design_cell"; preview_id=id, row=1, column="D", value="2")["ok"]
    end
end
