using Test, QingFeng, QFCore, QFData, QFScript

formula_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
    Dict{String,Any}("op"=>op,(String(k)=>v for (k,v) in kwargs)...)))
function formula_setup(table)
    QingFeng.SESSION[] = Session(table,"formula source",["keep"])
    QingFeng._desktop_clear_report!()
    formula_dispatch("refresh")["snapshot"]["table_generation"]
end

@testset "Formula catalog uses callable functions and typed templates" begin
    table = DataTable("Catalog";columns=[Column("x",[1.0,2.0,3.0]),Column("words",["a b","c d","e f"])])
    generation = formula_setup(table)
    reply = formula_dispatch("formula_source";table_generation=generation)
    @test reply["ok"] && !haskey(reply,"snapshot")
    catalog = reply["data"]["catalog"]
    @test length(catalog) >= 70
    @test Set(c["name"] for c in catalog) == Set(list_formula_functions())
    for entry in catalog
        reference = entry["name"] in ("Word","Concat") ? ":words" : ":x"
        formula = replace(entry["template"],"«x»"=>reference)
        result = evaluate_formula(table,formula)
        @test length(result) == 3
    end
    @test evaluate_formula(table,"SHASHTrans(:x, 0, 1, 0, 1)") ≈ table[:x]
    @test evaluate_formula(table,"Weibull Distribution(Weibull Quantile(0.75, 2, 3), 2, 3)") ≈ fill(0.75,3)
    @test evaluate_formula(table,"Weibull Density(0, 1, 2)") == fill(0.5,3)
    @test evaluate_formula(table,"Weibull Density(0, 2, 2)") == zeros(3)
    @test_throws ArgumentError evaluate_formula(table,"Random Weibull(2, -1)")
    @test_throws ArgumentError evaluate_formula(table,"Weibull Quantile(1.1, 2, 1)")
    @test_throws ArgumentError evaluate_formula(table,"SHASHTrans(:x, 0, 0, 0, 1)")
end

@testset "Formula preview, create, edit, failure atomicity and persistence" begin
    table = DataTable("Formulas";columns=[Column("x",Union{Missing,Float64}[1,missing,3]),
        Column("温度 \"A\"",[2.0,4.0,6.0]),Column("words",["a","b","c"])])
    generation = formula_setup(table)
    table.row_states.excluded[1] = true
    table.row_states.hidden[3] = true
    states = copy(table.row_states)
    report = AnalysisReport(:Distribution,Dict(),OutlineNode("Keep",[TextNode("keep result")]))
    QingFeng.LAST_REPORT[] = report
    call(op="formula_preview";kw...) = formula_dispatch(op;table_generation=generation,
        column="",name="Result",formula=":x * 2",data_type="Numeric",modeling_type="Continuous",seed=5,kw...)
    preview = call()
    @test preview["ok"] && !haskey(preview,"snapshot")
    @test [v["value"] for v in preview["data"]["preview"]] == [2.0,nothing,6.0]
    @test n_cols(table) == 3 && table.row_states == states
    @test QingFeng.LAST_REPORT[] === report && QingFeng.SESSION[].script == ["keep"]
    for kw in [(formula="UnknownFunction()",),(formula=":absent + 1",),(formula=":words",),
        (name="x",),(formula=":Result + 1",),(data_type="Character",),(table_generation=generation-1,)]
        @test !call("formula_apply";kw...)["ok"]
        @test n_cols(table) == 3 && QingFeng.LAST_REPORT[] === report && QingFeng.SESSION[].script == ["keep"]
    end
    applied = call("formula_apply")
    @test applied["ok"] && applied["data"]["applied"]
    @test isequal(table[:Result],Union{Missing,Float64}[2,missing,6])
    @test get_property(column(table,"Result"),Formula).expr == ":x * 2"
    @test table.row_states == states && QingFeng.LAST_REPORT[] === nothing
    @test !only(c for c in applied["snapshot"]["columns"] if c["name"] == "Result")["editable"]
    source = formula_dispatch("formula_source";table_generation=generation,column="Result")["data"]
    @test source["formula"] == ":x * 2" && source["data_type"] == "Numeric"
    ref = only(c for c in source["columns"] if c["name"] == "温度 \"A\"")["reference"]
    @test evaluate_formula(table, ref) == table[Symbol("温度 \"A\"")]
    @test call("formula_apply";name="Next",formula=":Result + 1")["ok"]
    # Move dependent column ahead of its source to exercise graph ordering.
    table.columns = table.columns[[5,1,2,3,4]]
    @test call("formula_apply";column="Result",formula=":x * 3")["ok"]
    @test isequal(table[:Next],Union{Missing,Float64}[4,missing,10])
    before = deepcopy(table)
    @test !call("formula_apply";column="Result",formula=":Next + 1")["ok"]
    @test all(isequal(a.data,b.data) for (a,b) in zip(table.columns,before.columns))
    @test get_property(column(table,"Result"),Formula).expr == ":x * 3"
    @test call("formula_apply";name="Text",formula="Char(:x)",data_type="Character",modeling_type="Nominal")["ok"]
    @test table[:Text] == ["1",".","3"]
    # The recorded edit is replayable by the safe script interpreter.
    run_script(":Result << Set Formula( :x * 4 );";table)
    @test isequal(table[:Next],Union{Missing,Float64}[5,missing,13])
    mktempdir() do dir
        path = joinpath(dir,"formulas.qf")
        save_table(table,path)
        restored = load_table(path)
        @test get_property(column(restored,"Result"),Formula).expr == ":x * 4"
        restored[:x][1] = 10
        refresh_formulas!(restored)
        @test restored[:Result][1] == 40 && restored[:Next][1] == 41
    end
end

@testset "Formula random preview/apply, suppression, empty tables and graph errors" begin
    table = DataTable("Random";columns=[Column("x",[1.0,2.0,3.0])])
    generation = formula_setup(table)
    request(op;kw...) = formula_dispatch(op;table_generation=generation,column="",name="Random",
        formula="Random Normal()",data_type="Numeric",modeling_type="Continuous",seed=19,kw...)
    first_preview = request("formula_preview")["data"]
    second_preview = request("formula_preview")["data"]
    @test first_preview["preview"] == second_preview["preview"]
    @test request("formula_apply")["data"]["preview"] == first_preview["preview"]
    table.metadata["suppress_formulas"] = true
    before = copy(table[:Random])
    @test request("formula_apply";column="Random",formula=":x * 10")["ok"]
    @test table[:Random] == before
    @test request("formula_apply";name="Deferred",formula=":x * 2")["ok"]
    @test all(ismissing,table[:Deferred])
    refresh_formulas!(table)
    @test table[:Random] == before
    table.metadata["suppress_formulas"] = false
    refresh_formulas!(table)
    @test table[:Random] == [10,20,30] && table[:Deferred] == [2,4,6]
    set_property!(table,"Deferred",Formula("BadFunction()"))
    table[:x][1] = 9
    @test_throws ArgumentError refresh_formulas!(table)
    @test table[:Random] == [10,20,30]
    empty = DataTable("Empty";columns=[Column("x",Union{Missing,Float64}[];data_type=:Numeric,modeling_type=:Continuous)])
    generation = formula_setup(empty)
    @test !request("formula_apply";formula="BadFunction()")["ok"]
    @test request("formula_apply";formula=":x * 2")["ok"]
    @test eltype(empty[:Random]) == Union{Missing,Float64}
end
