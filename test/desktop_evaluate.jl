using Test, QingFeng, QFData, QFStats, QFCore, QFPlatforms
using LinearAlgebra, Statistics

@testset "observed design excludes rows and uses explicit region and Block" begin
    table = DataTable("observed"; columns=[Column("x", [-1.,1,-1,1,100,NaN]),
        Column("b", ["a","a","b","b","validation","a"]), Column("y", fill(missing,6))])
    exclude!(table,[5]); hide!(table,[1]); set_selected!(table,[2])
    before = deepcopy(table)
    f = [continuous_factor("x",-1,1)]
    r = evaluate_existing_design(table,f; block="b",model=:main,samples=128)
    @test r.rows == [1,2,3,4] && r.incomplete == [6] && r.excluded == 1
    @test r.block_levels == ["a","b"] && r.rank == 3 && r.df_error == 1
    @test r.relative_std_error ≈ [.5,.5,.5]
    @test r.leverage ≈ fill(.75,4)
    @test r.vif[2:3] ≈ [1.,1.]
    @test r.average_variance ≈ 1/3
    @test r.coefficients[2] == 1.5 && isnan(r.coefficients[1]) && isnan(r.coefficients[3])
    @test r.correlation ≈ Matrix(I,3,3)
    specific = evaluate_existing_design(table,f; block="b",model=:main,samples=128,block_level="a")
    @test specific.average_variance ≈ 7/12
    coefficients = evaluate_existing_design(table,f; block="b",model=:main,samples=128,power_mode=:coefficient)
    @test coefficients.power[2] > r.power[2]
    @test coefficients.coefficients[2] == 3
    @test isequal(table["x"],before["x"]) && table.row_states == before.row_states
    @test r.fds_variance == evaluate_existing_design(table,f;block="b",model=:main,samples=128).fds_variance
    @test_throws ArgumentError evaluate_existing_design(table,f;block="b",model=:rsm,samples=128)
    @test_throws ArgumentError evaluate_existing_design(table,f;block="x",model=:main,samples=128)
    @test_throws ArgumentError evaluate_existing_design(table,f;block="b",model=:main,alpha=0,samples=128)
    @test_throws ArgumentError evaluate_existing_design(table,[continuous_factor("x",-.5,.5)];block="b",model=:main,samples=128)
    @test_throws ArgumentError evaluate_existing_design(table,f;block="b",model=:main,block_level="validation",samples=128)
    @test_throws ArgumentError evaluate_existing_design(table,f;block="b",model=:main,power_mode=:unknown,samples=128)
    # Legacy Evaluate Design must not infer ranges/levels from excluded validation rows either.
    legacy = DataTable("legacy"; columns=[Column("x",[-1.,1,-1,1,100])])
    exclude!(legacy,[5])
    old = run_platform(:DOE,legacy,RoleSpec(x=[:x]);options=Dict(:design=>:evaluate))
    @test old.input[:evaluation].runs == 4
    @test old.input[:factors][1].high == 1
end
flush(stdout)

isfile(joinpath(@__DIR__,"..","examples","bioprocess-timing","author-day14.jmp")) &&
@testset "paper S1 and S2: 74 runs, full quadratic and fixed Block" begin
    root = joinpath(@__DIR__,"..","examples","bioprocess-timing")
    table = read_jmp(joinpath(root,"author-day14.jmp"))
    exclude!(table,collect(75:78))
    factors = continuous_factor.(["T1","T2","T3","DO1","DO2","DO3","SCD","Feed"],-1,1)
    r = evaluate_existing_design(table,factors;block="Block",samples=128)
    @test (r.n,r.parameters,r.rank,r.df_error) == (74,47,47,27)
    @test r.rows == collect(1:74)
    @test r.block_levels == ["1","0","2"]
    @test sum(r.leverage) ≈ 47
    @test r.average_variance ≈ .7381721469812488
    s1 = read_table(joinpath(root,"table-s1-design.csv"))
    map = read_table(joinpath(root,"s1-xlsx-jmp-row-map.csv"))
    @test all(abs(r.leverage[i] - parse(Float64, string(s1["Leverage"][Int(map["s1_run"][i])]))) <= .000501 for i in 1:74)
    s2 = read_table(joinpath(root,"table-s2-power.csv"))
    lookup = Dict(zip('A':'H',[f.name for f in factors]))
    for i in 1:n_rows(s2)
        label = string(s2["Term"][i])
        name = occursin("-",label) ? split(label,"-";limit=2)[2] :
            endswith(label,"²") ? lookup[first(label)] * "*" * lookup[first(label)] :
            length(label)==2 ? join([lookup[c] for c in label],"*") : "Block[$label]"
        j = findfirst(==(name),r.term_names)
        ismissing(s2["RelativeSE"][i]) && continue # Reference block has no displayed coefficient.
        @test j !== nothing
        j === nothing && continue
        @test abs(r.relative_std_error[j] - s2["RelativeSE"][i]) <= .000501
        for (field,col) in [(:vif,"VIF"),(:ri2,"Ri2"),(:power,"Power")]
            ismissing(s2[col][i]) && continue
            @test abs(getproperty(r,field)[j] - s2[col][i]) <= .000501
        end
    end
    # Settings and rows are reusable; no response or cache is consumed in evaluation.
    QingFeng.SESSION[] = Session(table, "paper", String[])
    QingFeng._desktop_clear_report!()
    gen = QingFeng._desktop_snapshot()["table_generation"]
    source = QingFeng._desktop_evaluate(Dict("table_generation"=>gen),"evaluate_design_source")
    @test source["total_rows"] == 78 && source["excluded"] == 4
    request = Dict{String,Any}("table_generation"=>gen,
        "factors"=>[Dict("name"=>f.name,"low"=>-1,"high"=>1) for f in factors],
        "block"=>"Block","model"=>"rsm","samples"=>128,"language"=>"zh","save_setup"=>true)
    done = QingFeng._desktop_evaluate(request,"evaluate_design_run")
    @test done["runs"] == 74 && done["setup_saved"]
    report = QingFeng.LAST_REPORT[]
    @test occursin("模型秩",render_text(report)) && occursin("逐行杠杆值",render_text(report))
    @test QingFeng._desktop_evaluate(request,"evaluate_design_run")["setup_saved"] == false
    report = QingFeng.LAST_REPORT[]
    settings = deepcopy(table.metadata["existing_design_evaluation"])
    bad = merge(request,Dict("table_generation"=>gen+1))
    @test_throws ArgumentError QingFeng._desktop_evaluate(bad,"evaluate_design_run")
    @test QingFeng.LAST_REPORT[] === report && table.metadata["existing_design_evaluation"] == settings
    @test_throws ArgumentError QingFeng._desktop_evaluate(merge(request,Dict("rmse"=>0)),"evaluate_design_run")
    @test QingFeng.LAST_REPORT[] === report
    mktempdir() do directory
        path = joinpath(directory,"evaluated.qf")
        save_table(table,path)
        restored = load_table(path)
        @test restored.metadata["existing_design_evaluation"] == settings
        @test restored.row_states.excluded == table.row_states.excluded
        @test isequal(restored["Titer"],table["Titer"])
    end
    QingFeng._desktop_clear_report!()
end
flush(stdout)
