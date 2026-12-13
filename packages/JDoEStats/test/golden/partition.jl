# Partition: hand-checkable trees (one obvious cut, SS and G² by formula, LogWorth from the F / χ²
# p-value with the Bonferroni multiplier), minimum size, nominal and ordinal predictors, informative
# missing, validation portion, prune worst, leaf report, column contributions, candidates, predictions.
using Distributions
using Random
using Statistics

@testset "golden: partition" begin
    x = Float64[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    y = Float64[1, 1.2, 0.8, 1.1, 0.9, 5, 5.2, 4.8, 5.1, 4.9]
    dt = DataTable("p"; columns = [Column("x", x), Column("y", y)])
    t = partition(dt, :y, [:x]; splits = 1, minimum_size = 2)
    @test t.kind === :continuous && t.splits == 1 && length(t.nodes) == 3
    root = t.nodes[1]
    @test root.term === :x && root.cut == 6.0
    @test t.nodes[2].label == "x<6.0" && t.nodes[3].label == "x>=6.0"
    @test t.nodes[2].n == 5 && t.nodes[3].n == 5
    ml = mean(y[1:5]); mr = mean(y[6:10]); m = mean(y)
    ss = 5 * (ml - m)^2 + 5 * (mr - m)^2
    @test root.statistic ≈ ss
    sse = sum(abs2, y[1:5] .- ml) + sum(abs2, y[6:10] .- mr)
    F = ss / (sse / 8)
    p = ccdf(FDist(1, 8), F)
    @test root.candidates == 7                                       # cuts with both sides ≥ 2
    @test root.logworth ≈ -log10(min(1, p * 7))
    @test t.rsquare ≈ 1 - sse / sum(abs2, y .- m)
    @test t.rmse ≈ sqrt(sse / (10 - 2))
    @test t.history[1].splits == 0 && t.history[1].rsquare ≈ 0 && t.history[end].splits == 1
    @test t.contributions[1].term === :x && t.contributions[1].splits == 1 && t.contributions[1].portion ≈ 1
    @test t.predicted[1] ≈ ml && t.predicted[10] ≈ mr
    @test t.leaf_of == vcat(fill(2, 5), fill(3, 5))
    lr = leaf_report(t)
    @test length(lr) == 2 && lr[1].label == "x<6.0" && lr[1].count == 5 && lr[1].mean ≈ ml
    t0 = partition(dt, :y, [:x])
    @test t0.splits == 0 && length(t0.nodes) == 1 && t0.rsquare ≈ 0 && t0.rmse ≈ std(y)
    tm = partition(dt, :y, [:x]; splits = 3, minimum_size = 3)
    @test tm.splits <= 3 && all(nd.n >= 3 for nd in tm.nodes if nd.left == 0)
    cands = partition_candidates(t0, dt, 1)
    @test length(cands) == 1 && cands[1].term === :x && cands[1].statistic ≈ ss && cands[1].cut == 6.0
    @test cands[1].candidates == 1                                   # minimum size 5 leaves one cut

    rng = MersenneTwister(5)
    dt2 = DataTable("p2"; columns = [Column("x", x), Column("z", randn(rng, 10)), Column("y", y)])
    t2 = partition(dt2, :y, [:x, :z]; splits = 1, minimum_size = 2)
    @test t2.nodes[1].term === :x
    @test sum(c.portion for c in t2.contributions) ≈ 1 && [c.splits for c in t2.contributions] == [1, 0]

    g = ["a", "a", "b", "b", "c", "c", "a", "b", "c", "c"]
    yg = Float64[1, 1, 5, 5, 9, 9, 1, 5, 9, 9]
    dt3 = DataTable("p3"; columns = [Column("g", g), Column("y", yg)])
    t3 = partition(dt3, :y, [:g]; splits = 1, minimum_size = 2)
    @test t3.nodes[1].term === :g && t3.nodes[1].cut == ["a", "b"] && t3.nodes[1].candidates == 2
    @test t3.nodes[2].label == "g(a, b)" && t3.nodes[3].label == "g(c)"
    mg = mean(yg)
    @test t3.nodes[1].statistic ≈ 6 * (3 - mg)^2 + 4 * (9 - mg)^2

    yn = ["lo", "lo", "lo", "lo", "lo", "hi", "hi", "hi", "hi", "hi"]
    dt4 = DataTable("p4"; columns = [Column("x", x), Column("yn", yn)])
    t4 = partition(dt4, :yn, [:x]; splits = 1, minimum_size = 2)
    @test t4.kind === :nominal && t4.levels == ["hi", "lo"] && t4.nodes[1].cut == 6.0
    @test t4.nodes[1].statistic ≈ 2 * 10 * log(2)                    # perfect 5 / 5 split
    @test t4.rsquare ≈ 1 && t4.misclassification == 0
    @test t4.nodes[2].probs == [0.0, 1.0] && t4.nodes[3].counts == [5, 0]
    @test size(t4.probabilities) == (10, 2) && t4.predicted[1] == 2.0
    lr4 = leaf_report(t4)
    @test lr4[2].counts == [5, 0] && lr4[1].probs == [0.0, 1.0]

    xm = Vector{Union{Missing,Float64}}(x); xm[3] = missing
    dt5 = DataTable("p5"; columns = [Column("x", xm), Column("y", y)])
    t5 = partition(dt5, :y, [:x]; splits = 1, minimum_size = 2)
    @test t5.nodes[1].imputes == 1 && t5.nodes[1].missing_side === :left && t5.nodes[2].n == 5
    te = partition(dt5, :y, [:x]; splits = 1, minimum_size = 2, missing_rule = :exclude)
    @test te.nodes[1].imputes == 0 && te.nodes[2].n + te.nodes[3].n == 9

    tv = partition(dt2, :y, [:x, :z]; splits = 1, minimum_size = 1, validation_portion = 0.3, seed = 2)
    @test length(tv.valid_rows) == 3 && length(tv.train_rows) == 7
    @test isfinite(tv.rsquare_validation) && tv.history[end].splits == 1

    tp = partition(dt, :y, [:x]; splits = 2, minimum_size = 2)
    @test tp.splits == 2 && length(tp.nodes) == 5
    pr = prune_worst(tp, dt)
    @test pr.splits == 1 && length(pr.nodes) == 3 && pr.nodes[1].cut == 6.0
    @test pr.history[end].splits == 1 && length(pr.history) == length(tp.history) + 1
    @test_throws ArgumentError prune_worst(partition(dt, :y, [:x]), dt)

    o = ["L1", "L2", "L3", "L1", "L2", "L3", "L1", "L2", "L3", "L3"]
    yo = Float64[1, 10, 5, 1, 10, 5, 1, 10, 5, 5]
    dt6 = DataTable("p6"; columns = [Column("o", o), Column("y", yo)])
    set_modeling_type!(dt6, "o", :Ordinal)
    t6 = partition(dt6, :y, [:o]; splits = 1, minimum_size = 2)
    @test t6.nodes[1].cut == ["L1"]                                   # order-preserving splits only
    t6n = partition(dt6, :y, [:o]; splits = 1, minimum_size = 2, ordinal_restricts_order = false)
    @test t6n.nodes[1].cut == ["L1", "L3"]                            # levels ordered by the response mean
    @test_throws ArgumentError partition(dt, :y, Symbol[])
    @test_throws ArgumentError partition(dt, :y, [:x]; validation_portion = 1.0)
    @test_throws ArgumentError partition(dt, :y, [:x]; missing_rule = :nope)
    tc = partition(dt2, :y, [:x, :z]; splits = 1, minimum_size = 2, criterion = :statistic)
    @test tc.nodes[1].term === :x && tc.criterion === :statistic
    tvr = partition(dt2, :y, [:x, :z]; splits = 1, minimum_size = 1, validation_rows = [3, 7, 10])
    @test tvr.valid_rows == [3, 7, 10] && length(tvr.train_rows) == 7
    @test_throws ArgumentError partition(dt, :y, [:x]; criterion = :nope)
end
