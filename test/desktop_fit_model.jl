using Test, QingFeng, QFCore, QFData, QFStats, QFScript

# Inspect the actual platform report, not a second independently fitted model.
function fit_section(node, label)
    node isa OutlineNode || return nothing
    node.text == label && return only(node.children)
    for child in node.children
        found = fit_section(child,label)
        found === nothing || return found
    end
    nothing
end
function fit_session(table)
    QingFeng.SESSION[] = Session(table,"fit-model-test",String[])
    QingFeng._desktop_clear_report!()
    QingFeng._desktop_snapshot()["table_generation"]
end
fit_run(request) = QingFeng._desktop_guarded_operation(request,"fit_model_run")

@testset "Structured Fit Model effects, errors and setup history" begin
    xname = "温度 * [A], \"quoted\" & RS"
    x = Float64.(repeat(-2:2,4))
    z = Float64.(repeat([-1,-.3,.4,1],inner=5))
    y = 2 .+ x .- z .+ .4x.*z .+ .2x.^2 .+ .05sin.(1:20)
    table = DataTable("effects";columns=[Column(xname,x),Column("z",z),Column("y",y),
        Column("y2",2y .+ .03cos.(1:20)),Column("g",repeat(["a","b"],inner=10))])
    generation = fit_session(table)
    req = Dict{String,Any}("table_generation"=>generation,"y"=>["y"],"by"=>String[],
        "effects"=>[[xname],["z"],["z",xname],[xname,"z"],[xname,xname]])
    @test QingFeng._desktop_fit_model(req,"fit_model_source")["saved_setup"] === nothing
    done = fit_run(req)
    @test done["changed"] && done["setup_saved"] && length(done["effects"]) == 4
    @test done["effects"][3] == [xname,"z"]
    @test length(QingFeng._DESKTOP_UNDO) == 1
    report = QingFeng.LAST_REPORT[]
    @test length(fit_section(report.root,"Parameter Estimates").rows) == 5
    @test length(fit_section(report.root,"Parameter Estimates").columns) == 7
    @test fit_section(report.root,"Press") !== nothing
    setup = deepcopy(table.metadata["desktop_fit_model"])
    replay = only(run_script(only(filter(s->s.name=="Model",table.table_scripts)).source;table))
    @test replay isa AnalysisReport
    @test fit_section(replay.root,"Summary of Fit").rows == fit_section(report.root,"Summary of Fit").rows
    @test fit_section(replay.root,"Press").rows == fit_section(report.root,"Press").rows
    @test !fit_run(req)["changed"] && length(QingFeng._DESKTOP_UNDO) == 1
    report = QingFeng.LAST_REPORT[]
    script = copy(QingFeng.SESSION[].script)
    invalid = [Dict("table_generation"=>generation+1),Dict("y"=>String[]),Dict("y"=>["g"]),
        Dict("y"=>["y","y"]),Dict("effects"=>[["missing"]]),Dict("effects"=>[["y"]]),
        Dict("effects"=>[["g","g"]]),Dict("effects"=>[fill("z",11)]),
        Dict("effects"=>[[1]]),Dict("effects"=>[]),Dict("by"=>["z"]),Dict("by"=>["y"]),
        Dict("level"=>1),Dict("level"=>NaN),Dict("center_polynomials"=>"bad"),
        Dict("effects"=>[["z"]],"y"=>["y","g"])]
    for change in invalid
        @test_throws Exception fit_run(merge(req,change))
        @test QingFeng.LAST_REPORT[] === report
        @test QingFeng.SESSION[].script == script
        @test table.metadata["desktop_fit_model"] == setup
        @test table[xname] == x && table["y"] == y
        @test length(QingFeng._DESKTOP_UNDO) == 1
    end
    # A failure in a later By group cannot publish an earlier group's fit.
    bad = deepcopy(table); bad["y"][11:20] .= NaN
    g2 = fit_session(bad)
    @test_throws Exception fit_run(merge(req,Dict("table_generation"=>g2,"by"=>["g"])))
    @test QingFeng.LAST_REPORT[] === nothing && isempty(QingFeng.SESSION[].script)
    @test bad.metadata["desktop_fit_model"] == setup
    generation = fit_session(table); req["table_generation"] = generation
    multi = merge(req,Dict("y"=>["y","y2"],"by"=>["g"],"effects"=>[[xname]],"save_setup"=>false))
    @test !fit_run(multi)["changed"]
    @test length(QingFeng.LAST_REPORT[].root.children) >= 2
    @test table.metadata["desktop_fit_model"] == setup
    table.metadata["locked"] = true
    @test_throws ArgumentError fit_run(req)
    @test !fit_run(merge(req,Dict("save_setup"=>false)))["changed"]
    @test isempty(QingFeng._DESKTOP_UNDO)
    table.metadata["locked"] = false
    # Rename only exact column references; preserve operator characters in names.
    QingFeng._desktop_guarded_operation(Dict("table_generation"=>generation,"action"=>"rename",
        "columns"=>[xname,"y"],"mappings"=>[Dict("from"=>xname,"to"=>"Temperature"),Dict("from"=>"y","to"=>"Response")]),"column_menu")
    renamed = table.metadata["desktop_fit_model"]
    @test renamed["y"] == ["Response"] && renamed["effects"][1] == ["Temperature"]
    @test renamed["effects"][4] == ["Temperature","Temperature"]
    mktempdir() do dir
        path = joinpath(dir,"fit.qf"); save_table(table,path); restored = load_table(path)
        @test restored.metadata["desktop_fit_model"] == renamed
        @test restored["Temperature"] == x
    end
    # Changed settings have ordinary undo/redo semantics.
    fit_run(merge(req,Dict("y"=>["Response"],"effects"=>[["z"]])))
    @test length(QingFeng._DESKTOP_UNDO) == 2
    QingFeng._desktop_guarded_operation(Dict("table_generation"=>generation,"action"=>"undo"),"table_options")
    @test table.metadata["desktop_fit_model"] == renamed
    QingFeng._desktop_guarded_operation(Dict("table_generation"=>generation,"action"=>"redo"),"table_options")
    @test table.metadata["desktop_fit_model"]["effects"] == [["z"]]
    QingFeng._desktop_clear_report!()
end
flush(stdout)

@testset "Save specification without fitting and recall without document edits" begin
    table = DataTable("save";columns=[Column("x",Float64.(1:8)),Column("y",Float64.([2,3,3,5,6,6,8,8])),Column("hidden",ones(8))])
    table.metadata["desktop_columns"] = Dict("hidden"=>Dict("excluded"=>true))
    gen = fit_session(table)
    req = Dict{String,Any}("table_generation"=>gen,"y"=>["y"],"effects"=>[["x"]],"level"=>.9,"save_setup"=>false)
    source() = QingFeng._desktop_fit_model(req,"fit_model_source")
    @test getindex.(source()["columns"],"name") == ["x","y"]
    @test source()["recall_setup"] === nothing
    @test QingFeng._desktop_guarded_operation(req,"fit_model_save")["setup_saved"]
    @test QingFeng.LAST_REPORT[] === nothing && isempty(QingFeng.SESSION[].script)
    @test source()["recall_setup"] === nothing
    @test !QingFeng._desktop_guarded_operation(req,"fit_model_save")["setup_saved"]
    @test length(QingFeng._DESKTOP_UNDO) == 1
    replay = only(run_script(only(table.table_scripts).source;table))
    @test "Lower 90%" in fit_section(replay.root,"Parameter Estimates").columns
    @test !fit_run(req)["setup_saved"]
    @test source()["recall_setup"]["level"] == .9
    @test length(QingFeng._DESKTOP_UNDO) == 1
    # Powers and joint interactions use structured columns, not text concatenation.
    @test fit_run(merge(req,Dict("effects"=>[["x"],["x","x"],["x","x","x"]])))["effects"][3] == ["x","x","x"]
    @test length(fit_section(QingFeng.LAST_REPORT[].root,"Parameter Estimates").rows) == 4
    QingFeng._desktop_clear_report!()
end
flush(stdout)

isfile(joinpath(@__DIR__,"..","examples","bioprocess-timing","02_训练与验证划分.qf")) &&
@testset "Paper first fixed Lactate model through desktop operation" begin
    path = joinpath(@__DIR__,"..","examples","bioprocess-timing","02_训练与验证划分.qf")
    table = load_table(path); raw = deepcopy(table)
    generation = fit_session(table)
    QingFeng._desktop_guarded_operation(Dict("table_generation"=>generation,"name"=>"Log Lactate",
        "formula"=>"Log(:Lactate)"),"formula_apply")
    effects = [["T1"],["T2"],["T3"],["DO1"],["DO2"],["SCD"],["Feed"],
        ["T1","DO1"],["T2","DO1"],["T3","DO1"],["DO1","DO1"],["DO2","SCD"],
        ["T1","Feed"],["Feed","Feed"]]
    req = Dict("table_generation"=>generation,"y"=>["Log Lactate"],"effects"=>effects)
    @test fit_run(req)["setup_saved"]
    root = QingFeng.LAST_REPORT[].root
    summary = Dict(row[1]=>row[2] for row in fit_section(root,"Summary of Fit").rows)
    @test summary["Observations (or Sum Wgts)"] == 74
    @test summary["RSquare"] ≈ .910376971528 atol=1e-11
    @test summary["RSquare Adj"] ≈ .889110490196 atol=1e-11
    @test summary["Root Mean Square Error"] ≈ .514750400783 atol=1e-11
    @test only(fit_section(root,"Press").rows)[2] ≈ .555886739317 atol=1e-11
    @test fit_section(root,"Analysis of Variance").rows[2][2] == 59
    @test length(fit_section(root,"Parameter Estimates").rows) == 15
    @test all(isequal(table[c.name],c.data) for c in raw.columns)
    @test table.row_states == raw.row_states
    @test table["Log Lactate"] ≈ log.(table["Lactate"])
    # Current pure error is grouped by used model predictors: document the limit.
    @test fit_section(root,"Lack Of Fit").rows[2][2] == 11
    mktempdir() do dir
        path = joinpath(dir,"lactate.qf"); save_table(table,path); restored = load_table(path)
        @test restored.metadata["desktop_fit_model"]["effects"] == effects
        @test restored.row_states == raw.row_states
    end
    QingFeng._desktop_clear_report!()
end
flush(stdout)
