using Test
using QingFeng
using QFData

@testset "Specialized Modeling, Extended Control Charts & Compare Designs" begin
    # 1. Text Explorer, Nonlinear, Gaussian Process, Time Series Forecast, MDS, LCA, MDMCC, Short Run, Laney P'/U'
    n = 16
    x1 = Float64[0.5 * i for i in 1:n]
    x2 = Float64[cos(0.4 * i) + 2.0 for i in 1:n]
    y_nl = Float64[10.0 * x1[i] / (2.0 + x1[i]) + 0.05 * sin(i) for i in 1:n]
    y_ts = Float64[10.0 + 0.8 * i + 0.2 * cos(i) for i in 1:n]
    defects = Float64[2, 5, 3, 6, 4, 3, 7, 2, 5, 4, 3, 6, 4, 2, 5, 4]
    sizes = fill(100.0, n)
    part = String[isodd(i) ? "PartA" : "PartB" for i in 1:n]
    cat1 = String[i <= 8 ? "High" : "Low" for i in 1:n]
    cat2 = String[i <= 8 ? "Yes" : "No" for i in 1:n]
    notes = String[isodd(i) ? "sensor voltage drift calibration" : "temperature pressure stability test" for i in 1:n]
    dt = DataTable("SpecTest"; columns = [
        Column("X1", x1), Column("X2", x2), Column("Y_NL", y_nl), Column("Y_TS", y_ts),
        Column("Defects", defects), Column("Size", sizes),
        Column("Part", part; data_type = :Character, modeling_type = :Nominal),
        Column("Cat1", cat1; data_type = :Character, modeling_type = :Nominal),
        Column("Cat2", cat2; data_type = :Character, modeling_type = :Nominal),
        Column("Notes", notes; data_type = :Character, modeling_type = :Nominal),
    ])
    QingFeng.SESSION[] = QingFeng.Session()
    QingFeng.SESSION[].table = dt
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))

    function launch_ok(platform::String, roles::Dict; options = nothing)
        req = Dict{String,Any}("op" => "launch", "platform" => platform, "roles" => roles)
        options === nothing || (req["options"] = options)
        res = QingFeng.desktop_dispatch(req)
        @test res["ok"] == true
        @test res["snapshot"]["report"]["ok"] == true
        @test !isempty(res["snapshot"]["plot_paths"])
        return res
    end

    launch_ok("TextExplorer", Dict("y" => ["Notes"]))
    launch_ok("Nonlinear", Dict("y" => ["Y_NL"], "x" => ["X1"]))
    launch_ok("GaussianProcess", Dict("y" => ["Y_NL"], "x" => ["X1", "X2"]))
    launch_ok("TimeSeriesForecast", Dict("y" => ["Y_TS"]); options = Dict("horizon" => "6"))
    launch_ok("MultidimensionalScaling", Dict("y" => ["X1", "X2", "Y_NL"]))
    launch_ok("LatentClassAnalysis", Dict("y" => ["Cat1", "Cat2"]); options = Dict("nclusters" => "2"))
    launch_ok("ModelDrivenMCC", Dict("y" => ["X1", "X2", "Y_NL"]))
    launch_ok("ShortRunChart", Dict("y" => ["Y_NL"], "x" => ["Part"]))
    launch_ok("LaneyPChart", Dict("y" => ["Defects"], "x" => ["Size"]))
    launch_ok("LaneyUChart", Dict("y" => ["Defects"], "x" => ["Size"]))

    # 2. DOE > Fit Two Level Screening (Lenth PSE) + Compare Designs
    f1 = Float64[-1, 1, -1, 1, -1, 1, -1, 1]
    f2 = Float64[-1, -1, 1, 1, -1, -1, 1, 1]
    f3 = Float64[-1, -1, -1, -1, 1, 1, 1, 1]
    resp = Float64[10.0 + 4.0 * f1[i] - 2.0 * f2[i] + 0.1 * f3[i] + 1.5 * f1[i] * f2[i] for i in 1:8]
    doe_dt = DataTable("Screen8"; columns = [
        Column("F1", f1), Column("F2", f2), Column("F3", f3), Column("Yield", resp),
    ])
    QingFeng.SESSION[].table = doe_dt
    QingFeng.desktop_dispatch(Dict("op" => "refresh"))

    launch_ok("FitTwoLevelScreening", Dict("y" => ["Yield"], "x" => ["F1", "F2", "F3"]))

    cmp_ref = QingFeng.desktop_dispatch(Dict("op" => "compare_designs", "model" => "interactions"))
    @test cmp_ref["ok"] == true
    @test occursin("Compared", cmp_ref["message"])
    @test cmp_ref["snapshot"]["report"]["ok"] == true
    @test !isempty(cmp_ref["snapshot"]["plot_paths"])

    # Compare against an explicit second design file
    mktempdir() do dir
        p2 = joinpath(dir, "d2.qf")
        QFData.save_table(doe_dt, p2)
        cmp_file = QingFeng.desktop_dispatch(Dict("op" => "compare_designs", "model" => "main", "second_path" => p2))
        @test cmp_file["ok"] == true
        @test cmp_file["snapshot"]["report"]["ok"] == true
    end
end
