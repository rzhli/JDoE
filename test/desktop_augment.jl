using Test, QingFeng, QFData, QFCore, QFStats
using QFScript, QFPlatforms

augment_call(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kwargs)...)))

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Fixed-run augmentation kernel" begin
        factors = [continuous_factor("X", -1, 1)]
        table = DataTable("Original"; columns = [Column("X", [-1, -1]), Column("Y", [10., 11.]), Column("Note", ["a", "b"])])
        table.columns[2].properties |> p -> push!(p, Units("g/L"))
        table.table_scripts = [TableScript("Original Script", "Show(1);")]
        table.row_states.selected[2] = true
        for criterion in (:d, :i)
            result = augment_design(table, factors, main_effects_model(1); runs = 2, criterion, seed = 7, starts = 2)
            @test result.rows[1:2] == [[-1.], [-1.]]
            @test result.rows[3:4] == [[1.], [1.]]
            @test evaluate_design(result).d_efficiency ≈ 100
            @test column(result.table, "X").data == [-1, -1, 1, 1]
            @test isequal(column(result.table, "Y").data, [10., 11., missing, missing])
            @test column(result.table, "Y").data_type == :Numeric
            @test column(result.table, "Note").data_type == :Character
            @test result.table.row_states.selected == [false, true, false, false]
            @test first(result.table.table_scripts).source == "Show(1);"
            @test only(column(result.table, "Y").properties).text == "g/L"
            @test n_rows(table) == 2
        end
        # A two-level design cannot estimate curvature until interior runs are added.
        f2 = [continuous_factor("A", -1, 1), continuous_factor("B", -1, 1)]
        corners = DataTable("Corners"; columns = [Column("A", [-1,-1,1,1]), Column("B", [-1,1,-1,1])])
        rsm = augment_design(corners, f2, rsm_model(f2); runs = 4, starts = 2, seed = 9)
        X, _ = model_matrix(rsm.rows, f2, rsm_model(f2))
        @test QFStats.LinearAlgebra.rank(X) == 6
        @test rsm.rows[1:4] == [[-1.,-1.], [-1.,1.], [1.,-1.], [1.,1.]]
        @test rsm.rows == augment_design(corners, f2, rsm_model(f2); runs = 4, starts = 2, seed = 9).rows
        # Excluded rows may have missing/out-of-range settings; retain them without using them.
        excluded = DataTable("Excluded"; columns = [Column("X", [-1., 1., missing]), Column("Y", [1.,2.,3.])])
        excluded.row_states.excluded[3] = true
        ex = augment_design(excluded, factors, main_effects_model(1); runs = 2, starts = 1, seed = 8)
        @test n_rows(ex.table) == 5 && length(ex.rows) == 4
        @test ex.table.row_states.excluded == [false,false,true,false,false]
        @test isequal(column(ex.table,"X").data[1:3], column(excluded,"X").data)
        @test_throws ArgumentError augment_design(table, factors, main_effects_model(1); runs = 0)
        @test_throws ArgumentError augment_design(table, [continuous_factor("X",0,1)], main_effects_model(1); runs = 2)
        for name in ("A*B", "温度\"水平")
            special = DataTable("Special"; columns = [Column(name, [-1.,-1.,1.,1.]), Column("Y,1", [1.,2.,5.,6.])])
            result = augment_design(special, [continuous_factor(name,-1,1)], main_effects_model(1);
                responses=[doe_response("Y,1")], runs=2, starts=1, seed=3)
            report = last(run_script(result.model_script; table=result.table))
            @test report isa AnalysisReport
            @test occursin(name, render_text(report))
        end
    end
    @testset "Open, preview, preserve data, save and reopen" begin
        dir = mktempdir()
        path = joinpath(dir, "original.csv")
        write(path, "温度,Batch,Dose,Y,Note\n-1,A,1,10,first\n1,B,3,20,second\n-1,B,1,11,third\n1,A,3,19,fourth\n")
        opened = augment_call("augment_design_open"; path)
        @test opened["ok"]
        source_id = opened["data"]["source_id"]
        @test opened["snapshot"]["page"]["total"] == 4
        source = deepcopy(QingFeng.SESSION[].table)
        active = QingFeng.SESSION[].table
        factors = [Dict("name"=>"温度", "kind"=>"continuous", "low"=>-1,"high"=>1),
            Dict("name"=>"Batch", "kind"=>"categorical", "levels"=>["A","B"]),
            Dict("name"=>"Dose", "kind"=>"discrete_numeric", "levels"=>["1","3"])]
        responses = [Dict("name"=>"Y", "goal"=>"none")]
        request = (; source_id, factors, responses, model="main", added_runs=4, starts=2, seed=19)
        preview = augment_call("augment_design_preview"; request...)
        @test preview["ok"]
        @test QingFeng.SESSION[].table === active
        @test preview["data"]["before"]["rank"] == 3
        @test preview["data"]["after"]["rank"] == 4
        preview_id = preview["data"]["preview_id"]
        @test !augment_call("augment_design_table"; source_id, preview_id=preview_id+1)["ok"]
        @test !augment_call("augment_design_preview"; request..., criterion="invalid")["ok"]
        @test !augment_call("augment_design_open"; path=joinpath(dir,"absent.csv"))["ok"]
        @test QingFeng.SESSION[].table === active
        made = augment_call("augment_design_table"; source_id, preview_id)
        @test made["ok"]
        table = QingFeng.SESSION[].table
        @test n_rows(table) == 8
        for c in source.columns
            @test isequal(column(table,c.name).data[1:4], c.data)
            @test column(table,c.name).data_type == c.data_type
        end
        @test all(ismissing, column(table,"Y").data[5:8])
        @test all(ismissing, column(table,"Note").data[5:8])
        @test column(table,"Dose").modeling_type == :Nominal
        @test column(table,"Design Stage").data == vcat(fill("Original",4),fill("Added",4))
        @test any(s->s.name=="Augmented Model", table.table_scripts)
        savepath = joinpath(dir,"augmented.qf")
        saved = augment_call("save"; path=savepath)
        @test saved["ok"]
        @test augment_call("open"; path=savepath)["ok"]
        reopened = QingFeng.SESSION[].table
        @test isequal(column(reopened,"Y").data,column(table,"Y").data)
        opened2 = augment_call("augment_design_open"; path=savepath)
        @test opened2["ok"]
        @test opened2["data"]["saved_terms"] == [[0,0,0],[1,0,0],[0,1,0],[0,0,1]]
        @test !augment_call("augment_design_table"; source_id, preview_id)["ok"]
        # Numeric-column roles and factor ranges are restored after reopening.
        @test count(c->c["role"]=="factor", opened2["data"]["columns"]) == 3
        @test only(filter(c->c["name"]=="Y", opened2["data"]["columns"]))["role"] == "response"
    end
    if haskey(ENV, "QF_CASE_JMP")
        @testset "Original bioprocess JMP case" begin
            opened = augment_call("augment_design_open"; path=ENV["QF_CASE_JMP"])
            @test opened["ok"]
            original = deepcopy(QingFeng.SESSION[].table)
            @test n_rows(original) == 78 && n_cols(original) == 99
            source_id = opened["data"]["source_id"]
            values = Float64.(column(original,"T1").data)
            factors = [Dict("name"=>"T1", "kind"=>"continuous", "low"=>minimum(values), "high"=>maximum(values))]
            responses = [Dict("name"=>"Titer", "goal"=>"none")]
            preview = augment_call("augment_design_preview"; source_id, factors, responses, added_runs=4, starts=1, seed=1)
            @test preview["ok"]
            @test augment_call("augment_design_table"; source_id, preview_id=preview["data"]["preview_id"])["ok"]
            result = QingFeng.SESSION[].table
            @test n_rows(result) == 82
            for c in original.columns
                @test isequal(column(result,c.name).data[1:78],c.data)
            end
            @test result.metadata["jmp"] == original.metadata["jmp"]
            @test all(ismissing,column(result,"Titer").data[79:82])
            @test all(ismissing,column(result,"DO1").data[79:82])
        end
    end
end
