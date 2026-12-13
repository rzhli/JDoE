using Test
using JDoECore
using JDoEScript
using JDoEData
using Distributions
using JDoEPlatforms
using JDoEStats

@testset "JDoEScript" begin
    @testset "string quoting" begin
        @test script_string("plain") == "\"plain\""
        @test script_string("a\"b\\c") == "\"a\\\"b\\\\c\""
        @test script_header() == "// JDoE script"
    end

    @testset "recorder" begin
        rec = ScriptRecorder()
        record_open!(rec, "/tmp/my data.csv")
        @test rec.lines == ["dt = Open( \"/tmp/my data.csv\" );"]

        record_open!(rec, "/x.csv"; table_name = "raw")
        @test rec.lines[end] == "raw = Open( \"/x.csv\" );"

        record_statement!(rec, "Distribution( Y( :x ) );")
        @test length(rec.lines) == 3

        report = AnalysisReport(:Distribution, Dict(:Y => [:x]),
                                OutlineNode("Distribution", ReportNode[]);
                                script = ["Distribution( Y( :x ) );"])
        record_report!(rec, report)
        @test rec.lines[end] == "Distribution( Y( :x ) );"
    end

    @testset "emission" begin
        rec = ScriptRecorder()
        record_open!(rec, "/tmp/a.csv")
        record_statement!(rec, "Distribution( Y( :x ) );")
        out = to_script(rec)
        @test startswith(out, "// JDoE script")
        @test occursin("dt = Open( \"/tmp/a.csv\" );", out)
        @test occursin("Distribution( Y( :x ) );", out)
        @test endswith(out, "\n")

        noheader = to_script(rec; header = "")
        @test startswith(noheader, "dt = Open(")

        @test occursin("B;", to_script(["A;", "B;"]))
    end
end

@testset "P5 language core" begin
    @testset "parser" begin
        @test parse_script("a = 1 + 2") == Expr(:call, :assign, :a, Expr(:call, :add, 1.0, 2.0))
        b = parse_script("x = 1; y = 2\nz = 3")
        @test b isa Expr && b.head === :block && length(b.args) == 3
        t = parse_script("dt << Set Text( \"hi\" )")
        @test t == Expr(:send, :dt, Expr(:call, :settext, "hi"))
        f = parse_script("Fit Model( Y( :y ), Effects( x ), Run );")
        @test f == Expr(:call, :fitmodel, Expr(:call, :y, Expr(:col, "y")),
                        Expr(:call, :effects, :x), :run)
        m = parse_script("For( i = 1, i <= 5, i++, s = s + i )")
        @test m == Expr(:call, :for, Expr(:call, :assign, :i, 1.0),
                        Expr(:call, :lessorequal, :i, 5.0),
                        Expr(:call, :increment, :i),
                        Expr(:call, :assign, :s, Expr(:call, :add, :s, :i)))
        lst = parse_script("L = List( 1, 2, 3, )")          # trailing comma (Observed)
        @test lst == Expr(:call, :assign, :l, Expr(:call, :list, 1.0, 2.0, 3.0))  # names are case-insensitive
        msg = parse_script("Life Distribution( Y( :t ), <<Fit Lognormal, <<Set Scale( Nonparametric ) )")
        @test msg.args[3] == Expr(:message, :fitlognormal)
        @test msg.args[4] == Expr(:message, Expr(:call, :setscale, :nonparametric))
        @test parse_script("").head === :block && isempty(parse_script("").args)
        @test_throws ArgumentError parse_script("a = ")
        @test_throws ArgumentError parse_script(")")
    end

    @testset "interpreter" begin
        @test run_script("2 * 3 + 1")[1] == 7.0
        @test run_script("a = 2; b = 3; a * b")[end] == 6.0
        @test run_script("If( 1 > 2, 10, 20 )")[1] == 20.0
        @test run_script("If( 2 > 1, 10, 20 )")[1] == 10.0
        @test run_script("If( ., 1, 2 )")[1] === missing
        @test run_script("1 + .")[1] === missing
        @test run_script("s = 0; For( i = 1, i <= 10, i++, s = s + i ); s")[end] == 55.0
        @test run_script("n = 1; While( n < 5, n = n * 2 ); n")[end] == 8.0
        @test run_script("\"a\" || \"b\"")[1] == "ab"
        @test run_script("3 == 3")[1] == 1.0
        @test run_script("3 != 3")[1] == 0.0
        @test run_script("{1, 2, \"a\"}")[1] == Any[1.0, 2.0, "a"]
        @test run_script("N Items( {1, 2, 3} )")[1] == 3.0
        @test run_script("[ [1, 2], [3, 4] ]")[1] == [1.0 2.0; 3.0 4.0]
        @test run_script("J( 2, 2, 0 )")[1] == zeros(2, 2)
        @test run_script("L = {10, 20, 30}; L[2]")[end] == 20.0
        @test run_script("L = {10, 20, 30}; L[1] = 5; L[1]")[end] == 5.0
        @test run_script("fact = Function( {n}, If( n <= 1, 1, n * fact( n - 1 ) ) ); fact( 5 )")[end] == 120.0
        @test run_script("f = Function( {x}, Return( x * 2 ); 99 ); f( 21 )")[end] == 42.0
        @test run_script("c = Expr( 1 + 2 ); Eval( c )")[end] == 3.0
        el = run_script("Eval List( List( J( 2, 1, . ), J( 3, 1, 7 ) ) )")
        @test length(el[end]) == 2
        @test size(el[end][2]) == (3, 1)
        @test run_script("Choose( 2, \"a\", \"b\", \"c\" )")[1] == "b"
        @test isempty(run_script(""))
        io = IOBuffer()
        run_script("Show( 1 + 1 )"; env = ScriptEnv(out = io))
        @test String(take!(io)) == "2.0\n"
        @test run_script("Normal Distribution( 1.5, 0, 1 )")[1] ≈ cdf(Normal(), 1.5)
        @test run_script("Normal Density( 0.5 )")[1] ≈ pdf(Normal(), 0.5)
        @test run_script("Normal Quantile( 0.975 )")[1] ≈ quantile(Normal(), 0.975)
        @test run_script("t Distribution( 2.0, 5 )")[1] ≈ cdf(TDist(5), 2.0)
        @test run_script("F Quantile( 0.95, 3, 12 )")[1] ≈ quantile(FDist(3, 12), 0.95)
        @test run_script("ChiSquare Quantile( 0.99, 1 )")[1] ≈ quantile(Chisq(1), 0.99)
        @test run_script("Binomial Distribution( 2, 10, 0.5 )")[1] ≈ cdf(Binomial(10, 0.5), 2)
        @test run_script("Poisson Distribution( 3, 2 )")[1] ≈ cdf(Poisson(2), 3)
        @test run_script("Normal Distribution( ., 0, 1 )")[1] === missing
        @test_throws ArgumentError run_script("nosuchfunction( 1 )")
        @test_throws ArgumentError run_script("NoSuchName + 1")
    end

    @testset "table messages" begin
        env = ScriptEnv()
        run_script("""
        dt = Sample Data();
        dt << Select Where( 1 == 1 );
        """; env = env)
        dt = env.table
        @test dt isa JDoEData.DataTable
        @test n_selected(dt) == n_rows(dt)
        run_script("dt << New Column( \"Double\", Formula( 2 * :Yield ) );"; env = env)
        @test has_column(dt, :Double)
        @test get_property(column(dt, :Double), Formula) !== nothing
        y = column(dt, :Yield).data
        d = column(dt, :Double).data
        @test all(i -> d[i] isa Real ? d[i] == 2 * y[i] : d[i] === missing, eachindex(y))
        @test run_script("dt << Get Name"; env = env)[1] == dt.name
        @test run_script("dt << Get N Rows"; env = env)[1] == Float64(n_rows(dt))
        @test_throws ArgumentError run_script("dt << Subset( 1 )"; env = env)
    end

    @testset "cell access on the current table (P8)" begin
        env = ScriptEnv()
        t = DataTable("cells"; columns = [Column("y", [1.0, missing, 3.0]),
                                          Column("g", ["a", "b", "c"]),
                                          Column("Two Words", ["p", "q", "r"])])
        @test run_script(":y[1];"; env = env, table = t)[1] == 1.0
        @test run_script(":y[2];"; env = env)[1] === missing
        @test run_script(":y[1] = 42.5;"; env = env)[1] == 42.5
        @test column(t, :y).data[1] == 42.5
        run_script(":y[1] = .;"; env = env)
        @test column(t, :y).data[1] === missing
        run_script(":y[1] = 10;"; env = env)
        @test column(t, :y).data[1] == 10.0
        @test run_script(":g[3];"; env = env)[1] == "c"
        run_script(":Name( \"Two Words\" )[2] = \"replay\";"; env = env)
        @test column(t, "Two Words").data[2] == "replay"
        @test_throws ArgumentError run_script(":Nope[1] = 1;"; env = env)
        @test_throws ArgumentError run_script(":Nope[1];"; env = env)
        fresh = ScriptEnv()
        @test_throws ArgumentError run_script(":y[1] = 1;"; env = fresh)
    end
end

@testset "platform command replay (P5)" begin
    function parity(platform, dt, roles; kwargs...)
        rep = run_platform(platform, dt, roles; kwargs...)
        vals = run_script(join(rep.script, "\n"); table = dt)
        rep2 = vals[end]
        @test rep2 isa AnalysisReport
        rep2 isa AnalysisReport || return nothing
        @test render_text(rep2) == render_text(rep)
        return nothing
    end

    sample = sample_table()
    parity(:Distribution, sample, RoleSpec(y = [:Yield]);
           options = Dict(:normal_quantile_plot => true))
    parity(:Correlation, sample, RoleSpec())
    parity(:FitModel, sample, RoleSpec(y = :Yield, x = [:Temperature]))
    parity(:FitYbyX, sample, RoleSpec(y = :Yield, x = :Temperature); options = Dict(:fit_line => true))
    parity(:ControlChart, sample, RoleSpec(y = :Temperature, x = :Replicate))

    mv = DataTable("mv"; columns = [Column("a", [1.0, 1.6, 0.7, 1.3, 10.0, 10.8, 9.5, 10.4]),
                                    Column("b", [2.0, 2.4, 1.5, 2.2, 20.0, 20.6, 19.2, 20.5]),
                                    Column("c", [1.0, 1.4, 0.5, 1.1, 5.0, 5.6, 4.4, 5.3]),
                                    Column("g", ["u", "u", "u", "u", "v", "v", "v", "v"])])
    parity(:Multivariate, mv, RoleSpec(y = [:a, :b, :c]))
    parity(:Multivariate, mv, RoleSpec(y = [:a, :b, :c]);
           options = Dict(:nonparametric => [:spearman, :kendall], :outlier_analysis => [:mahalanobis],
                          :correlation_probability => true, :ci_of_correlation => true,
                          :cronbach_alpha => true, :covariance_matrix => true,
                          :simple_statistics => true, :hotelling => true))
    parity(:PrincipalComponents, mv, RoleSpec(y = [:a, :b, :c]);
           options = Dict(:on => :covariances, :scree_plot => true, :loading_matrix => true))
    parity(:FactorAnalysis, mv, RoleSpec(y = [:a, :b, :c]); options = Dict(:nfactors => 1))
    parity(:Discriminant, mv, RoleSpec(x = :g, y = [:a, :b, :c]);
           options = Dict(:method => :regularized, :lambda => 0.1, :gamma => 0.05,
                          :discriminant_scores => true))
    parity(:HierarchicalCluster, mv, RoleSpec(y = [:a, :b, :c]);
           options = Dict(:method => :average, :nclusters => 2, :standardize => false))
    # K Means: the kernel draws a fresh RNG each run and the script carries no
    # seed (deferred: add a seed form to the emitter), so check the replay's
    # shape rather than full-tree parity.
    kmrep = run_platform(:KMeansCluster, mv, RoleSpec(y = [:a, :b, :c]); options = Dict(:nclusters => 2))
    kmvals = run_script(join(kmrep.script, "\n"); table = mv)
    @test kmvals[end] isa AnalysisReport
    kmvals[end] isa AnalysisReport && @test kmvals[end].input[:Y] == kmrep.input[:Y]
    parity(:PartialLeastSquares, mv, RoleSpec(y = [:a], x = [:b, :c]);
           options = Dict(:validation => :loo, :nfactors => 2, :method => :simpls))

    owd = DataTable("ow"; columns = [Column("y", [1.0, 2, 3, 4, 2, 3, 4, 5, 3, 4, 5, 6]),
                                     Column("g", repeat(["a", "b", "c"], 4)),
                                     Column("x", collect(1.0:12.0))])
    parity(:FitYbyX, owd, RoleSpec(y = :y, x = :g);
           options = Dict(:means_std_dev => true, :compare_means => [:tukey, :student]))
    lgd = DataTable("lg"; columns = [Column("x", collect(1.0:8.0)),
                                     Column("yes", ["n", "n", "n", "y", "n", "y", "y", "y"])])
    parity(:FitYbyX, lgd, RoleSpec(y = :yes, x = :x); options = Dict(:inverse_prediction => 0.5))
    cgd = DataTable("cg"; columns = [Column("yes", ["y", "n", "y", "n", "y", "n", "y", "n"]),
                                     Column("by", ["p", "p", "q", "q", "p", "q", "p", "q"])])
    parity(:FitYbyX, cgd, RoleSpec(y = :yes, x = :by))
    glmd = DataTable("glm"; columns = [Column("x", collect(1.0:8.0)), Column("cnt", [1, 2, 2, 3, 5, 5, 7, 8])])
    parity(:FitModel, glmd, RoleSpec(y = :cnt, x = [:x]);
           personality = :generalized_linear_model, options = Dict(:distribution => :poisson, :link => :log))
    parity(:FitModel, lgd, RoleSpec(y = :yes, x = [:x]); personality = :nominal_logistic)

    pard = DataTable("par"; columns = [Column("cause", ["b", "a", "c", "a", "b", "a", "d", "b"]),
                                       Column("g", ["u", "u", "v", "v", "u", "v", "u", "v"])])
    parity(:Pareto, pard, RoleSpec(y = :cause, x = [:g]))
    parity(:Partition, sample, RoleSpec(y = :Yield, x = [:Temperature]))

    surv = DataTable("surv"; columns = [Column("t", [1.0, 2, 3, 4, 5, 6, 7, 8]),
                                        Column("c", [1, 1, 0, 1, 0, 1, 1, 1])])
    parity(:Survival, surv, RoleSpec(y = :t, x = :c); options = Dict(:show_confid_interval => true))
    parity(:LifeDistribution, surv, RoleSpec(y = :t); options = Dict(:censor => :c))

    fx = DataTable("fx"; columns = [Column("t", [5.0, 7, 9, 11, 13, 6, 8, 10, 14, 16, 12, 15, 18, 20, 22, 17, 19, 21, 24, 26]),
                                    Column("c", [1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 0, 1, 0, 1, 1, 1]),
                                    Column("x", repeat([10.0, 20.0], 10))])
    parity(:FitLifeByX, fx, RoleSpec(y = :t, x = :x); options = Dict(:censor => :c))
    gd = DataTable("rg"; columns = [Column("t", [1.0, 3.0, 7.0, 15.0, 25.0, 40.0, 60.0, 90.0, 100.0])])
    parity(:ReliabilityGrowth, gd, RoleSpec(y = :t))
    dg = DataTable("deg"; columns = [Column("y", [5.0, 4.8, 4.6, 4.4, 4.9, 4.7, 4.5, 4.3, 5.1, 4.9, 4.7, 4.5]),
                                     Column("t", repeat([0.0, 1.0, 2.0, 3.0], 3)),
                                     Column("unit", repeat(["a", "b", "c"], inner = 4))])
    parity(:Degradation, dg, RoleSpec(y = :y, x = :t); options = Dict(:label => :unit))
    rec = DataTable("rec"; columns = [Column("sys", ["A", "A", "A", "B", "B"]),
                                      Column("age", [1.0, 3.0, 5.0, 2.0, 4.0])])
    parity(:Recurrence, rec, RoleSpec(y = :age); options = Dict(:label => :sys))
    parity(:ReliabilityForecast, fx, RoleSpec(y = :t);
           options = Dict(:format => :time_to_event, :censor => :c))

    cf = DataTable("cont"; columns = [Column("x", collect(1.0:12.0)),
                                      Column("z", [1.0, 2, 1, 2, 3, 4, 2, 3, 4, 5, 3, 4]),
                                      Column("y", [2.0, 4, 3, 6, 8, 10, 5, 7, 9, 12, 8, 10])])
    parity(:Profiler, sample, RoleSpec(y = :Yield, x = [:Temperature]);
           options = Dict(:confidence_intervals => true))
    parity(:ContourProfiler, cf, RoleSpec(y = [:y], x = [:x, :z]))
end

@testset "DOE replay (P5)" begin
    dtd = DataTable("doe"; columns = [Column("X1", [1.0, 2, 1, 2]), Column("X2", [1.0, 1, 2, 2]),
                                      Column("Y", [1.0, 2, 3, 4])])
    cf = [JDoEStats.continuous_factor("X1", 1, 2), JDoEStats.continuous_factor("X2", 1, 2)]
    function doe_parity(dt, roles; kwargs...)
        rep = run_platform(:DOE, dt, roles; kwargs...)
        vals = run_script(rep.script[1]; table = dt)      # script[2] is the Model script
        rep2 = vals[end]
        @test rep2 isa AnalysisReport
        rep2 isa AnalysisReport || return nothing
        @test render_text(rep2) == render_text(rep)
        return nothing
    end
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :full_factorial, :factors => cf,
                                               :center_points => 2, :replicates => 2, :seed => 7))
    cf5 = [JDoEStats.continuous_factor("X$i", 1, 2) for i in 1:5]
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :screening, :factors => cf5, :seed => 7))
    cf3 = [JDoEStats.continuous_factor("X$i", 0, 1) for i in 1:3]
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :custom, :factors => cf3, :terms => :interactions,
                                               :runs => 12, :seed => 7))
    cf6 = [JDoEStats.continuous_factor("X$i", -1, 1) for i in 1:6]
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :definitive_screening, :factors => cf6, :seed => 7))
    mix = [JDoEStats.continuous_factor("X$i", 0, 1) for i in 1:3]
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :mixture, :factors => mix,
                                               :type => :simplex_lattice, :levels => 2))
    doe_parity(dtd, RoleSpec(); options = Dict(:design => :space_filling, :factors => cf3,
                                               :runs => 12, :seed => 7))

    # Evaluate Design on a built design table.
    ff = run_platform(:DOE, dtd, RoleSpec(); options = Dict(:design => :full_factorial, :factors => cf, :seed => 7))
    dtab = ff.input[:table]
    ev = run_platform(:DOE, dtab, RoleSpec(); options = Dict(:design => :evaluate, :factors => cf,
                                                             :responses => [JDoEStats.doe_response("Y")]))
    vals = run_script(ev.script[1]; table = dtab)
    @test vals[end] isa AnalysisReport
    vals[end] isa AnalysisReport && @test render_text(vals[end]) == render_text(ev)

    # The Model script (no Run) is not a launch command.
    @test_throws ArgumentError run_script(
        "Fit Model( Effects( X1 ), Y( :Y ), Personality( \"Standard Least Squares\" ) );"; table = dtd)
end
