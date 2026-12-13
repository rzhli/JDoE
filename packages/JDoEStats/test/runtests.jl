using Test
using JDoEData
using JDoEStats

@testset "JDoEStats" begin
    @testset "descriptive statistics" begin
        dt = DataTable("t"; columns = [
            Column("x", [1.0, 2, 3, 4, 5, missing]),
            Column("y", ["a", "b", "c", "d", "e", "f"]),
        ])
        r = describe_numeric(dt)
        @test r.nrows == 6
        @test r.variables == [:x]
        @test r.n == [5]
        @test r.n_missing == [1]
        @test r.mean[1] ≈ 3.0
        @test r.std[1] ≈ sqrt(2.5)
        @test r.min[1] == 1.0
        @test r.max[1] == 5.0
        @test r.q1[1] ≈ 1.5                 # reference (n+1)p definition
        @test r.median[1] ≈ 3.0
        @test r.q3[1] ≈ 4.5
        @test_throws ArgumentError describe_numeric(
            DataTable("t"; columns = [Column("y", ["a", "b"])]))

        # table-column entry points share the vector definitions
        @test quantiles(dt, :x).values[7] ≈ 1.5
        @test quantiles(dt, "x").n == 5
        @test confidence_intervals(dt, :x).n == 5
    end

    @testset "moments" begin
        m = moments([1.0, 2, 3, 4, 5])
        @test m.n == 5
        @test m.sum ≈ 15.0
        @test m.mean ≈ 3.0
        @test m.std ≈ sqrt(2.5)
        @test m.variance ≈ 2.5
        @test m.se_mean ≈ sqrt(2.5) / sqrt(5)
        @test m.min == 1.0 && m.max == 5.0
        @test m.skewness ≈ 0.0 atol = 1e-12
        @test m.kurtosis ≈ -1.2 atol = 1e-12
        @test m.ci_low < 3.0 < m.ci_high
        @test m.ci_high - 3.0 ≈ 3.0 - m.ci_low

        # right-skewed data has positive skewness
        @test moments([1.0, 1, 1, 1, 10]).skewness > 0
        # too few observations leaves higher moments undefined
        @test isnan(moments([1.0]).skewness)
        @test isnan(moments([1.0, 2]).kurtosis)

        dtm = DataTable("t"; columns = [Column("x", [1.0, missing, 3.0])])
        mm = moments(dtm, :x)
        @test mm.n == 2
        @test mm.n_missing == 1
        @test mm.mean ≈ 2.0
    end

    include("golden/descriptive.jl")
    include("golden/intervals.jl")
    include("golden/fitting.jl")
    include("golden/fitting_families.jl")
    include("golden/fitting_discrete.jl")
    include("golden/hypothesis.jl")
    include("golden/oneway.jl")
    include("golden/fitmodel.jl")
    include("golden/logistic.jl")
    include("golden/glm.jl")
    include("golden/doe.jl")
    include("golden/power.jl")
    include("golden/multivariate.jl")
    include("golden/reliability.jl")
    include("golden/reliability_pass2.jl")
    include("golden/reliability_pass3.jl")
    include("golden/control.jl")
    include("golden/partition.jl")
    include("golden/profiler.jl")

    @testset "correlation" begin
        x = collect(1.0:5.0)
        dt = DataTable("t"; columns = [
            Column("x", x), Column("y", 2 .* x), Column("z", reverse(x)),
            Column("c", fill(1.0, 5)),
        ])
        r = correlation_matrix(dt)
        @test r.names == [:x, :y, :z, :c]
        @test r.matrix[1, 2] ≈ 1.0
        @test r.matrix[1, 3] ≈ -1.0
        @test r.matrix[2, 1] ≈ r.matrix[1, 2]
        @test r.matrix[1, 1] ≈ 1.0
        @test isnan(r.matrix[1, 4])        # constant column
        @test all(==(5), r.counts)
        @test_throws ArgumentError correlation_matrix(
            DataTable("t"; columns = [Column("x", x)]))

        dfm = DataTable("t"; columns = [
            Column("a", [1.0, 2, 3, missing]), Column("b", [2.0, 4, 6, 8])])
        rm = correlation_matrix(dfm)
        @test rm.counts[1, 2] == 3
        @test rm.counts[2, 2] == 4
        @test rm.matrix[1, 2] ≈ 1.0
    end

    @testset "linear regression" begin
        # Textbook example worked by hand:
        # slope 0.6, intercept 2.2, SSE 2.4, SST 6, Sxx 10, n 5.
        dt = DataTable("t"; columns = [
            Column("x", collect(1:5)), Column("y", [2.0, 4.0, 5.0, 4.0, 5.0])])
        res = fit_linear(dt, :y, [:x])
        @test res.coefnames == ["(Intercept)", "x"]
        @test res.estimate ≈ [2.2, 0.6]
        @test res.nobs == 5
        @test res.dof_residual == 3
        @test res.r2 ≈ 0.6
        @test res.adjr2 ≈ 1 - 0.4 * 4 / 3
        @test res.rmse ≈ sqrt(0.8)
        @test res.stderror[2] ≈ sqrt(0.08)
        @test res.tstat[2] ≈ 0.6 / sqrt(0.08)
        @test res.fstat ≈ 4.5
        @test res.f_pvalue ≈ res.pvalue[2]
        @test res.ci_low[2] < 0.6 < res.ci_high[2]
        @test isempty(res.warnings)

        @test fit_linear(dt, :y, :x).estimate ≈ res.estimate

        dtm = DataTable("t"; columns = [
            Column("x", collect(1:6)),
            Column("y", [2.0, 4.0, 5.0, 4.0, 5.0, missing])])
        @test fit_linear(dtm, :y, [:x]).nobs == 5

        a = [1.0, 2, 3, 4, 5, 6]
        b = [1.0, 0, 2, 1, 3, 0]
        dtx = DataTable("t"; columns = [
            Column("a", a), Column("b", b),
            Column("y", 1 .+ 2 .* a .+ 3 .* b)])
        rx = fit_linear(dtx, :y, [:a, :b])
        @test isapprox(rx.estimate, [1.0, 2.0, 3.0]; atol = 1e-8)
        @test rx.r2 ≈ 1.0
    end

    @testset "regression validation" begin
        dt = DataTable("t"; columns = [
            Column("x", [1.0, 2, 3, 4]), Column("y", [1.0, 3, 2, 5]),
            Column("s", ["a", "b", "c", "d"]), Column("k", fill(1.0, 4))])
        @test_throws ArgumentError fit_linear(dt, :y, Symbol[])
        @test_throws ArgumentError fit_linear(dt, :y, [:y])
        @test_throws ArgumentError fit_linear(dt, :y, [:x, :x])
        @test_throws ArgumentError fit_linear(dt, :y, [:nope])
        @test_throws ArgumentError fit_linear(dt, :y, [:s])
        @test_throws ArgumentError fit_linear(dt, :y, [:k])
        small = DataTable("t"; columns = [
            Column("x", [1.0, 2]), Column("y", [1.0, 2])])
        @test_throws ArgumentError fit_linear(small, :y, [:x])
    end
end
