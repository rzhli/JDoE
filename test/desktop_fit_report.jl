using Test, QingFeng, QFData, QFCore, QFStats

@testset "Fit report metadata, restore and selected-effect deletion" begin
    x = Float64.(repeat(-2:2,4)); z = repeat([-1.,-.3,.4,1.],inner=5)
    dt = DataTable("Report";columns=[Column("x",x),Column("z",z),
        Column("y",2 .+ x .- z .+ .4x.*z .+ .03sin.(1:20))])
    QingFeng.SESSION[] = Session(dt,"report-test",String[])
    generation = QingFeng._desktop_snapshot()["table_generation"]
    request = Dict{String,Any}("table_generation"=>generation,"y"=>["y"],
        "effects"=>[["x"],["z"],["x","z"]],"level"=>.9,"save_setup"=>false,"language"=>"zh-CN")
    QingFeng._desktop_fit_model(request,"fit_model_run")
    report = QingFeng.qf_report()
    @test report["title"] == "Fit Group"
    @test report["nodes"][1]["meta"]["layout"] == "fit_group"
    @test report["nplots"] == 6
    @test any(n->get(get(n,"meta",Dict()),"presentation","")=="effect_summary",report["nodes"])
    source = Dict("table_generation"=>generation,"from_report"=>true,"response"=>"y")
    setup = QingFeng._desktop_fit_model(source,"fit_model_source")["saved_setup"]
    @test setup["effects"] == request["effects"]
    @test setup["level"] == .9
    @test setup["language"] == "zh-CN"
    before = deepcopy(dt)
    @test_throws ArgumentError QingFeng._desktop_fit_model(merge(source,Dict("effect_indices"=>[4])),"fit_model_delete")
    @test_throws ArgumentError QingFeng._desktop_fit_model(merge(source,Dict("effect_indices"=>[1,2,3])),"fit_model_delete")
    @test QingFeng.qf_report() == report
    QingFeng._desktop_fit_model(merge(source,Dict("effect_indices"=>[3])),"fit_model_delete")
    after = QingFeng._desktop_fit_model(source,"fit_model_source")["saved_setup"]
    @test after["effects"] == [["x"],["z"]]
    @test after["level"] == .9
    @test after["language"] == "zh-CN"
    @test dt.row_states == before.row_states
    @test dt.metadata == before.metadata
    @test all(a.data==b.data for (a,b) in zip(dt.columns,before.columns))
    @test !haskey(dt.metadata,"desktop_fit_model")
    @test_throws ArgumentError QingFeng._desktop_fit_model(merge(source,Dict("response"=>"old")),"fit_model_source")

    add_column!(dt,Column("x*z",cos.(1:20)))
    add_column!(dt,Column("y2",column(dt,:y).data .+ .1cos.(1:20)))
    multiple=merge(request,Dict("y"=>["y","y2"],"effects"=>[["x"],["z"],["x*z"],["x","z"]],
        "effect_attributes"=>[["rs"],String[],String[],String[]],"press"=>false,"confidence_intervals"=>false))
    QingFeng._desktop_fit_model(multiple,"fit_model_run")
    original_group=QingFeng.LAST_REPORT[]
    current=QingFeng._desktop_fit_model(source,"fit_model_source")["saved_setup"]
    @test !current["press"] && !current["confidence_intervals"]
    @test current["effect_attributes"][1]==["rs"]
    @test occursin(" & RS",QingFeng._desktop_fit_model_script(current))
    QingFeng._desktop_fit_model(merge(source,Dict("effect_indices"=>[3])),"fit_model_delete")
    @test QingFeng.LAST_REPORT[].input[:Y]==[:y,:y2]
    @test QingFeng.LAST_REPORT[].root.children[3] === original_group.root.children[3]
    changed=QingFeng._desktop_fit_model(source,"fit_model_source")["saved_setup"]
    @test changed["effects"]==[["x"],["z"],["x","z"]]
    @test changed["effect_attributes"][1]==["rs"]
    unchanged=QingFeng._desktop_fit_model(merge(source,Dict("response"=>"y2")),"fit_model_source")["saved_setup"]
    @test unchanged["effects"]==multiple["effects"]
    @test !changed["press"] && !changed["confidence_intervals"]
    @test !unchanged["press"] && !unchanged["confidence_intervals"]
end

# Reference values: the author's saved "Fit Group: WITH outliers" script as run
# by the reference application on the same file (78 rows, no exclusions).
isfile(joinpath(@__DIR__, "..", "examples", "bioprocess-timing", "author-day14.jmp")) &&
@testset "Saved Fit Group table script reproduces the reference report" begin
    path = joinpath(@__DIR__, "..", "examples", "bioprocess-timing", "author-day14.jmp")
    dt = read_jmp(path)
    QingFeng.SESSION[] = Session(dt, "author-day14", String[])
    script = only(s for s in dt.table_scripts if s.name == "Fit Group: WITH outliers")
    QingFeng._desktop_run_script(script.source)
    report = QingFeng.LAST_REPORT[]
    @test report.platform === :FitModel && report.root.text == "Fit Group"
    @test [c.text for c in report.root.children] == "Response " .* ["Log[Lactate]", "Viability", "Titer", "LMW",
                                                                    "HMW", "APG", "BPG", "Oligo"]
    # Transform Column becomes a formula column; the source data stay as they were.
    @test n_rows(dt) == 78 && !any(dt.row_states.excluded)
    @test get_property(column(dt, "Log[Lactate]"), Formula).expr == "Log(:Lactate)"
    whole = report.root.children[1].children[1]
    section(name) = only(n for n in whole.children if n isa OutlineNode && n.text == name)
    value(name) = only(r[2] for r in section("Summary of Fit").children[1].rows if r[1] == name)
    @test value("Observations (or Sum Wgts)") == 78
    @test value("RSquare") ≈ 0.909459 atol = 5e-7
    @test value("RSquare Adj") ≈ 0.889339 atol = 5e-7
    @test value("Root Mean Square Error") ≈ 0.503173 atol = 5e-7
    @test value("Mean of Response") ≈ -3.84658 atol = 5e-6
    @test value("AICc") ≈ 138.4695 atol = 5e-5
    @test value("BIC") ≈ 167.2588 atol = 5e-5
    anova = section("Analysis of Variance").children[1].rows
    @test anova[1][2] == 14 && anova[2][2] == 63 && anova[3][2] == 77
    @test anova[1][3] ≈ 160.21909 atol = 5e-6
    @test anova[2][3] ≈ 15.95052 atol = 5e-6
    @test anova[1][5] ≈ 45.2014 atol = 5e-5
    lof = section("Lack Of Fit").children
    @test lof[1].rows[1][2] == 50 && lof[1].rows[2][2] == 13
    @test lof[1].rows[1][5] ≈ 0.6227 atol = 5e-5
    @test lof[1].rows[1][6] ≈ 0.8849 atol = 5e-5
    @test lof[1].meta["max_rsq"] ≈ 0.9733 atol = 5e-5
    estimates = section("Parameter Estimates").children[1]
    @test estimates.columns == ["Term", "Estimate", "Std Error", "t Ratio", "Prob>|t|", "Lower 95%", "Upper 95%",
                                "VIF", "LSV0.05", "LSN0.05", "AdjPower0.05"]
    @test length(estimates.rows) == 15
    reference = [  # Term, Estimate, Std Error, t Ratio, Lower, Upper, VIF, LSV, LSN, AdjPower
        ("Intercept", -3.980579, 0.098377, -40.46, -4.17717, -3.783988, missing, 0.196591, 15.87, 1.0),
        ("T1", -1.27064, 0.06988, -18.18, -1.410285, -1.130996, 1.0856853, 0.139644, 16.23, 1.0),
        ("T2", -0.265801, 0.067847, -3.92, -0.401382, -0.130219, 1.0437585, 0.135582, 25.14, 0.9560),
        ("T3", -0.617671, 0.072398, -8.53, -0.762347, -0.472995, 1.0591645, 0.144676, 17.17, 1.0),
        ("DO1", 0.7990408, 0.076567, 10.44, 0.646033, 0.9520485, 1.106713, 0.153008, 16.78, 1.0),
        ("DO2", 0.3431988, 0.074948, 4.58, 0.1934281, 0.4929695, 1.1755773, 0.149771, 21.48, 0.9910)]
    for (i, (term, est, se, t, lo, hi, vif, lsv, lsn, power)) in enumerate(reference)
        row = estimates.rows[i]
        @test row[1] == term
        @test row[2] ≈ est atol = 1e-6
        @test row[3] ≈ se atol = 1e-6
        @test row[4] ≈ t atol = 5e-3
        @test row[6] ≈ lo atol = 1e-6
        @test row[7] ≈ hi atol = 1e-6
        @test ismissing(vif) ? ismissing(row[8]) : isapprox(row[8], vif; atol = 1e-7)
        @test row[9] ≈ lsv atol = 1e-6
        @test row[10] ≈ lsn atol = 5e-3
        @test row[11] ≈ power atol = 5e-5
    end
    @test section("Durbin-Watson").children[1].rows[1][2] == 78
    @test size(section("Correlation of Estimates").children[1].rows, 1) == 15
    # The script-made report relaunches and edits like a dialog-made one.
    generation = QingFeng._desktop_snapshot()["table_generation"]
    source = Dict("table_generation" => generation, "from_report" => true, "response" => "Log[Lactate]")
    setup = QingFeng._desktop_fit_model(source, "fit_model_source")["saved_setup"]
    @test length(setup["effects"]) == 14
    @test setup["report_options"] == Dict("vif" => true, "parameter_power" => true,
                                          "correlation_of_estimates" => true, "durbin_watson" => true)
    QingFeng._desktop_fit_model(merge(source, Dict("effect_indices" => [14])), "fit_model_delete")
    edited = QingFeng.LAST_REPORT[]
    @test length(edited.root.children) == 8
    table = only(n for n in edited.root.children[1].children[1].children
                 if n isa OutlineNode && n.text == "Parameter Estimates").children[1]
    @test length(table.rows) == 14 && "VIF" in table.columns && "AdjPower0.05" in table.columns
    # Running the saved script again reuses the transform column.
    QingFeng._desktop_run_script(script.source)
    @test count(c -> c.name == "Log[Lactate]", dt.columns) == 1
    other = only(s for s in dt.table_scripts if s.name == "Fit Group: WITHOUT outliers")
    QingFeng._desktop_run_script(other.source)
    @test length(QingFeng.LAST_REPORT[].root.children) == 7
end
