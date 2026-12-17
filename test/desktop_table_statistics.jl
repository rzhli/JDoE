using Test, QingFeng, QFCore, QFData, QFStats

stat_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
    Dict{String,Any}("op"=>op, (String(k)=>v for (k,v) in kwargs)...)))
function stat_setup(table)
    QingFeng.SESSION[] = Session(table, "statistics source", ["keep"])
    QingFeng._desktop_clear_report!()
    stat_dispatch("refresh")["snapshot"]["table_generation"]
end
stat_col(reply, name) = only(c for c in reply["data"]["columns"] if c["name"] == name)

@testset "Header summaries: values, scope, read-only and pagination" begin
    table = DataTable("Statistics"; columns=[
        Column("x", Union{Missing,Float64}[1, missing, 3, Inf]),
        Column("group", [2, 1, 1, 2]; modeling_type=:Nominal),
        Column("empty", fill(missing,4); data_type=:Numeric, modeling_type=:Continuous),
        Column("constant", fill(14.0,4)),
        Column("text", Union{Missing,String}["", "B", missing, "B"])])
    generation = stat_setup(table)
    report = AnalysisReport(:Distribution,Dict(),OutlineNode("Keep",[TextNode("Read-only summary")]))
    QingFeng.LAST_REPORT[] = report
    table.row_states.hidden[1] = true
    table.row_states.excluded[3] = true
    table.row_states.selected[3] = true
    states = copy(table.row_states)
    call(;kw...) = stat_dispatch("table_summary"; table_generation=generation,kw...)
    page = stat_dispatch("page"; offset=2,limit=1)["snapshot"]["page"]
    reply = call()
    @test reply["ok"] && !haskey(reply,"snapshot")
    x = stat_col(reply,"x")
    @test x["n"] == 2 && x["missing"] == 2
    @test x["mean"] == 2 && x["median"] == 2 && x["std"] ≈ sqrt(2)
    @test sum(b["count"] for b in x["bars"]) == 2
    @test first(x["bars"])["high"] == 3 && last(x["bars"])["low"] == 1
    @test stat_col(reply,"group")["ncat"] == 2 && stat_col(reply,"group")["mode"] == "2"
    @test stat_col(reply,"group")["kind"] == "categorical"
    @test stat_col(reply,"text")["ncat"] == 2 && stat_col(reply,"text")["missing"] == 1
    @test stat_col(reply,"constant")["std"] == 0 && length(stat_col(reply,"constant")["bars"]) == 1
    @test stat_col(reply,"empty")["mean"] === nothing && stat_col(reply,"empty")["n"] == 0
    @test stat_col(call(;include_excluded=false),"x")["mean"] == 1
    @test stat_col(call(;track_selection=true),"x")["mean"] == 3
    @test stat_col(call(;track_selection=true,include_excluded=false),"x")["n"] == 0
    terms = [Dict("column"=>"group","values"=>["v:1"])]
    @test stat_col(call(;terms),"x")["mean"] == 3
    @test stat_col(call(;terms,invert=true),"x")["mean"] == 1
    @test !call(;table_generation=generation-1)["ok"]
    @test !call(;bins=0)["ok"] && !call(;join="invalid")["ok"]
    @test table.row_states == states && QingFeng.LAST_REPORT[] === report
    @test QingFeng.SESSION[].script == ["keep"]
    @test stat_dispatch("refresh")["snapshot"]["page"] == page

    many = DataTable("Many";columns=[Column("x",collect(1.0:601.0)),Column("id",string.(1:601))])
    generation = stat_setup(many)
    reply = stat_dispatch("table_summary";table_generation=generation)
    @test stat_col(reply,"x")["n"] == 601 && stat_col(reply,"x")["mean"] == 301
    @test last(stat_col(reply,"id")["bars"])["others"] == 596
    @test sum(b["count"] for b in stat_col(reply,"id")["bars"]) == 601
end

@testset "Row statistics: missing policy, atomic failure and persisted formula" begin
    table = DataTable("Rows";columns=[
        Column("A name",Union{Missing,Float64}[1,missing,3,missing]),
        Column("B",Union{Missing,Float64}[3,5,missing,missing]),
        Column("text",fill("x",4))])
    generation = stat_setup(table)
    call(op="row_statistics_preview";kw...) = stat_dispatch(op;table_generation=generation,
        columns=["A name","B"],statistic="mean",name="Result",kw...)
    before = deepcopy(table)
    preview = call()
    preview["ok"] || error(preview["error"])
    @test preview["ok"] && !haskey(preview,"snapshot")
    @test [v["value"] for v in preview["data"]["preview"]] == [2.0,5.0,3.0,nothing]
    @test preview["data"]["missing"] == 1 && n_cols(table) == 3
    @test [v["value"] for v in call(;skip_missing=false)["data"]["preview"]] == [2.0,nothing,nothing,nothing]
    @test [v["value"] for v in call(;statistic="n")["data"]["preview"]] == [2,1,1,0]
    @test [v["value"] for v in call(;statistic="nmissing")["data"]["preview"]] == [0,1,1,2]
    for (statistic,value) in [("sum",4),("min",1),("max",3),("median",2),("std",sqrt(2))]
        result = call(;statistic)
        @test result["ok"] && first(result["data"]["preview"])["value"] ≈ value
    end
    for kw in [(columns=String[],),(columns=["A name","A name"],),(columns=["text"],),
        (name="B",),(statistic="bad",),(table_generation=generation-1,)]
        @test !call("row_statistics_apply";kw...)["ok"]
        @test n_cols(table) == 3 && QingFeng.SESSION[].script == ["keep"]
        @test all(isequal(a.data,b.data) for (a,b) in zip(table.columns,before.columns))
    end
    result = call("row_statistics_apply")
    @test result["ok"] && result["data"]["applied"] && n_cols(table) == 4
    @test isequal(column(table,"Result").data,Union{Missing,Float64}[2,5,3,missing])
    @test get_property(column(table,"Result"),Formula) !== nothing
    @test length(QingFeng.SESSION[].script) == 2
    @test stat_dispatch("set_cell";row=1,column="B",value="9")["ok"]
    @test column(table,"Result").data[1] == 5
    mktempdir() do dir
        path = joinpath(dir,"rows.qf")
        save_table(table,path)
        restored = load_table(path)
        column(restored,"B").data[1] = 13
        refresh_formulas!(restored)
        @test column(restored,"Result").data[1] == 7
    end
end

isfile(joinpath(@__DIR__,"../examples/bioprocess-timing/day14-raw.xlsx")) &&
@testset "Bioprocess source screenshot values" begin
    source = QingFeng._optional_call(:QFConnectors,:prepare_excel_import,
        joinpath(@__DIR__,"../examples/bioprocess-timing/day14-raw.xlsx"); sheet="TREM_iDOE_long_pub(D14)")
    table = QingFeng._optional_call(:QFConnectors,:read_excel_import,source,Dict{String,Any}())
    generation = stat_setup(table)
    reply = stat_dispatch("table_summary";table_generation=generation)
    @test reply["ok"] && reply["data"]["rows"] == 78 && length(reply["data"]["columns"]) == 20
    @test stat_col(reply,"HMW")["n"] == 75 && stat_col(reply,"Oligo")["n"] == 75
    @test stat_col(reply,"Culture Day")["mean"] == 14 && stat_col(reply,"Culture Day")["std"] == 0
    @test stat_col(reply,"Block")["ncat"] == 4 && stat_col(reply,"Block")["mode"] == "1"
end
