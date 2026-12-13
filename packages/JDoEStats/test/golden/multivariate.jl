# Multivariate: exact two-variable PCA, MultivariateStats cross-checks, factor
# structure recovery with varimax, discriminant classification and canonical
# direction, cluster recovery, PLS identities (exact fit, VIP mean of squares),
# nonparametric correlations and Cronbach's alpha.
using Distributions
using LinearAlgebra
using Random
import MultivariateStats
import StatsBase

@testset "golden: multivariate" begin
    rng = MersenneTwister(61)
    n = 120
    z1 = randn(rng, n); z2 = randn(rng, n); z3 = randn(rng, n)
    a = z1; b = 0.8 .* z1 .+ 0.6 .* z2; c = 0.5 .* z1 .- 0.5 .* z2 .+ 0.7 .* z3; d = z3 .+ 0.1 .* randn(rng, n)
    dt = DataTable("mv"; columns = [Column("a", a), Column("b", b), Column("c", c), Column("d", d)])

    @testset "correlations, nonparametric, Cronbach, outliers" begin
        m = multivariate(dt, [:a, :b, :c, :d]; nonparametric = true)
        @test m.names == [:a, :b, :c, :d] && m.n == fill(n, 4)
        @test m.correlation ≈ cor(hcat(a, b, c, d))
        @test m.covariance ≈ cov(hcat(a, b, c, d))
        @test m.inverse_correlation ≈ inv(cor(hcat(a, b, c, d)))
        R = cor(hcat(a, b, c, d)); Ri = inv(R)
        @test m.partial_correlation[1, 2] ≈ -Ri[1, 2] / sqrt(Ri[1, 1] * Ri[2, 2])
        @test all(m.counts .== n)
        @test spearman_rho(1:10, (1:10) .^ 3)[1] ≈ 1.0
        @test spearman_rho(1:10, (1:10) .^ 3)[2] ≈ 0.0 atol = 1e-12
        @test spearman_rho(a, b)[1] ≈ StatsBase.corspearman(a, b)                         # cross-check
        @test kendall_tau(a, c)[1] ≈ StatsBase.corkendall(a, c)
        @test kendall_tau([1, 2, 2, 3], [1, 2, 3, 4])[1] ≈ StatsBase.corkendall([1, 2, 2, 3], [1, 2, 3, 4])
        @test kendall_tau(1:10, 10:-1:1)[1] ≈ -1.0
        @test kendall_tau([1, 2, 2, 3], [1, 2, 3, 4])[1] ≈ 5 / sqrt(5 * 6)             # τ-b: 5 concordant, one x tie
        @test hoeffding_d(1:20, (1:20) .^ 2) ≈ 1.0 atol = 1e-12
        @test abs(hoeffding_d(randn(MersenneTwister(1), 400), randn(MersenneTwister(2), 400))) < 0.01
        @test m.spearman[1, 2] ≈ spearman_rho(a, b)[1] && m.kendall[2, 3] ≈ kendall_tau(b, c)[1]
        @test all(m.spearman_p[i, j] >= 0 for i in 1:4 for j in 1:4 if i != j)
        pw = multivariate(DataTable("p"; columns = [Column("x", [1.0, 2, 3, 4, missing]), Column("y", [2.0, 4, 6, missing, 10]),
                                                  Column("z", [1.0, 1, 2, 2, 3])]), [:x, :y, :z]; method = :pairwise)
        @test pw.counts == [4 3 4; 3 4 4; 4 4 5] && pw.correlation[1, 2] ≈ 1.0
        @test_throws ArgumentError multivariate(dt, [:a])
        @test_throws ArgumentError multivariate(dt, [:a, :zz])

        items = DataTable("it"; columns = [Column("i$k", z1 .+ 0.5 .* randn(rng, n)) for k in 1:4])
        ca = cronbach_alpha(items, [:i1, :i2, :i3, :i4])
        X = hcat([items["i$k"] for k in 1:4]...)
        tot = vec(sum(X; dims = 2))
        @test ca.alpha ≈ 4 / 3 * (1 - sum(var(X[:, j]) for j in 1:4) / var(tot))
        @test length(ca.alpha_excluding) == 4 && all(ca.alpha_excluding .< ca.alpha .+ 0.2)
        @test 0.7 < ca.alpha < 1.0
        Rr = cor(X); rbar = (sum(Rr) - 4) / 12
        @test ca.standardized_alpha ≈ 4 * rbar / (1 + 3 * rbar)

        ht = hotelling_t2(dt, [:a, :b, :c]; mu0 = [0, 0, 0])
        @test ht.p == 3 && ht.n == n && ht.df1 == 3 && ht.df2 == n - 3
        dh = ht.mean; Sh = cov(hcat(a, b, c))
        @test ht.t2 ≈ n * (dh' * inv(Sh) * dh) && ht.f ≈ (n - 3) / (3 * (n - 1)) * ht.t2
        @test 0 <= ht.pvalue <= 1
        @test hotelling_t2(dt, [:a, :b, :c]; mu0 = ht.mean).t2 ≈ 0 atol = 1e-10
        @test_throws ArgumentError hotelling_t2(dt, [:a, :b]; mu0 = [0.0])

        od = outlier_distances(dt, [:a, :b, :c])
        @test sum(od.t2) ≈ 3 * (n - 1)                                              # Σd² = p(n−1)
        @test od.mahalanobis ≈ sqrt.(od.t2) && od.mahalanobis_ucl ≈ sqrt(od.t2_ucl)
        @test od.t2_ucl ≈ (n - 1)^2 / n * quantile(Beta(3 / 2, (n - 4) / 2), 0.95)
        @test all(od.jackknife .>= od.mahalanobis .- 1e-9)
        @test_throws ArgumentError outlier_distances(DataTable("s"; columns = [Column("x", [1.0, 2, 3]), Column("y", [2.0, 1, 4])]), [:x, :y])
    end

    @testset "principal components" begin
        two = DataTable("two"; columns = [Column("x", a), Column("y", b)])
        pc = principal_components(two, [:x, :y])
        r = cor(a, b)
        @test pc.eigenvalues ≈ [1 + abs(r), 1 - abs(r)] atol = 1e-10
        @test pc.percent ≈ 100 .* pc.eigenvalues ./ 2 && pc.cum_percent[end] ≈ 100
        @test abs.(pc.eigenvectors) ≈ fill(1 / sqrt(2), 2, 2) atol = 1e-10
        @test pc.loadings ≈ pc.eigenvectors .* sqrt.(pc.eigenvalues)'
        @test abs(cor(pc.scores[:, 1], pc.scores[:, 2])) < 1e-10
        @test var(pc.scores[:, 1]) ≈ pc.eigenvalues[1]
        cv = principal_components(dt, [:a, :b, :c, :d]; on = :covariances)
        ref = MultivariateStats.fit(MultivariateStats.PCA, Matrix(hcat(a, b, c, d)'); method = :cov, pratio = 1.0)
        @test cv.eigenvalues ≈ MultivariateStats.principalvars(ref) atol = 1e-8
        @test abs.(cv.eigenvectors) ≈ abs.(MultivariateStats.projection(ref)) atol = 1e-6
        @test abs.(cv.loadings) ≈ abs.(MultivariateStats.loadings(ref)) atol = 1e-6
        un = principal_components(dt, [:a, :b]; on = :unscaled)
        @test sum(un.eigenvalues) ≈ tr(hcat(a, b)' * hcat(a, b) / (n - 1))
        @test_throws ArgumentError principal_components(dt, [:a, :b]; on = :nope)
        @test_throws ArgumentError principal_components(DataTable("k"; columns = [Column("x", [1.0, 1, 1, 1]), Column("y", [1.0, 2, 3, 4])]), [:x, :y])
    end

    @testset "factor analysis: structure recovery, rotations" begin
        rngf = MersenneTwister(62)
        m = 400
        f1 = randn(rngf, m); f2 = randn(rngf, m)
        L0 = [0.9 0.0; 0.8 0.0; 0.7 0.0; 0.0 0.9; 0.0 0.8; 0.0 0.7]
        E = randn(rngf, m, 6) .* sqrt.(1 .- vec(sum(L0 .^ 2; dims = 2)))'
        Xf = hcat(f1, f2) * L0' .+ E
        fdt = DataTable("fa"; columns = [Column("v$j", Xf[:, j]) for j in 1:6])
        pa = factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 2)
        @test pa.method === :principal_axis && pa.rotation === :varimax && size(pa.rotated_loadings) == (6, 2)
        Lr = abs.(pa.rotated_loadings)
        # each variable loads on one rotated factor (≥ 0.5) and little on the other (≤ 0.3)
        @test all(j -> maximum(Lr[j, :]) > 0.5 && minimum(Lr[j, :]) < 0.3, 1:6)
        @test all(0 .<= pa.communalities .<= 1) && pa.uniqueness ≈ 1 .- pa.communalities
        @test sum(pa.variance_explained) ≈ sum(pa.rotated_loadings .^ 2)
        @test pa.rotation_matrix' * pa.rotation_matrix ≈ I(2) atol = 1e-8                  # orthogonal rotation
        ml = factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 2, method = :maximum_likelihood)
        @test all(j -> maximum(abs.(ml.rotated_loadings[j, :])) > 0.5, 1:6)
        for rot in (:none, :quartimax, :equamax, :promax)
            r = factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 2, rotation = rot)
            @test size(r.rotated_loadings) == (6, 2)
        end
        @test factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 2, rotation = :none).rotated_loadings ≈ pa.loadings
        @test_throws ArgumentError factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 6)
        @test_throws ArgumentError factor_analysis(fdt, [Symbol("v$j") for j in 1:6]; nfactors = 2, rotation = :nope)
    end

    @testset "discriminant analysis" begin
        rngd = MersenneTwister(63)
        g = vcat(fill("A", 40), fill("B", 40), fill("C", 40))
        x1 = vcat(randn(rngd, 40), randn(rngd, 40) .+ 6, randn(rngd, 40) .+ 12)
        x2 = vcat(randn(rngd, 40), randn(rngd, 40) .+ 6, randn(rngd, 40))
        ddt = DataTable("da"; columns = [Column("g", g), Column("x1", x1), Column("x2", x2)])
        da = discriminant(ddt, :g, [:x1, :x2])
        @test da.levels == ["A", "B", "C"] && da.n == [40, 40, 40] && da.priors ≈ fill(1 / 3, 3)
        @test da.misclassified <= 3 && sum(da.counts) == 120 && da.misclassification_rate == da.misclassified / 120
        @test all(isapprox.(sum(da.posterior; dims = 2), 1.0; atol = 1e-12))
        @test all(i -> da.predicted[i] == argmin(da.distances[i, :]), 1:120)       # equal priors, common covariance
        @test length(da.canonical_eigenvalues) == 2 && issorted(da.canonical_eigenvalues; rev = true)
        @test all(0 .< da.canonical_correlations .< 1) && sum(da.canonical_percent) ≈ 100
        lda = MultivariateStats.fit(MultivariateStats.MulticlassLDA, Matrix(hcat(x1, x2)'), g)
        P = MultivariateStats.projection(lda)
        c1 = da.canonical_coefficients[:, 1]
        @test abs(dot(c1, P[:, 1]) / (norm(c1) * norm(P[:, 1]))) > 0.999              # same leading direction
        prop = discriminant(ddt, :g, [:x1, :x2]; priors = :proportional)
        @test prop.priors ≈ fill(1 / 3, 3)
        quad = discriminant(ddt, :g, [:x1, :x2]; method = :quadratic)
        @test quad.misclassified <= 5
        reg = discriminant(ddt, :g, [:x1, :x2]; method = :regularized, lambda = 1.0, gamma = 0.0)
        @test reg.distances ≈ da.distances atol = 1e-8                                   # λ = 1 is the pooled covariance
        @test_throws ArgumentError discriminant(ddt, :g, [:x1]; method = :nope)
        @test_throws ArgumentError discriminant(ddt, :g, [:x1]; priors = [1.0, 2.0])
        @test_throws ArgumentError discriminant(ddt, :x1, [:x2])
    end

    @testset "clustering" begin
        rngc = MersenneTwister(64)
        cx = vcat(randn(rngc, 30), randn(rngc, 30) .+ 10, randn(rngc, 30) .+ 20)
        cy = vcat(randn(rngc, 30), randn(rngc, 30) .+ 10, randn(rngc, 30))
        truth = vcat(fill(1, 30), fill(2, 30), fill(3, 30))
        cdt = DataTable("cl"; columns = [Column("x", cx), Column("y", cy)])
        agree(a, b) = all(a[i] == a[j] for i in 1:length(a) for j in 1:length(a) if b[i] == b[j]) &&
                      length(unique(a)) == length(unique(b))
        hc = hierarchical_cluster(cdt, [:x, :y]; nclusters = 3)
        @test hc.method === :ward && hc.nclusters == 3 && sort(hc.counts) == [30, 30, 30]
        @test agree(hc.assignment, truth)
        @test length(hc.heights) == 89 && issorted(hc.heights)
        @test size(hc.means) == (3, 2)
        for m in (:average, :centroid, :single, :complete)
            @test agree(hierarchical_cluster(cdt, [:x, :y]; method = m, nclusters = 3).assignment, truth)
        end
        km = kmeans_cluster(cdt, [:x, :y]; nclusters = 3, seed = 5)
        @test agree(km.assignment, truth) && sort(km.counts) == [30, 30, 30] && km.converged
        @test kmeans_cluster(cdt, [:x, :y]; nclusters = 3, seed = 5).within_ss ≈ km.within_ss
        @test_throws ArgumentError hierarchical_cluster(cdt, [:x, :y]; method = :nope, nclusters = 3)
        @test_throws ArgumentError kmeans_cluster(cdt, [:x, :y]; nclusters = 1)
    end

    @testset "partial least squares" begin
        rngp = MersenneTwister(65)
        m = 60
        X = randn(rngp, m, 5)
        y = X * [1.0, 2.0, 0.0, -1.0, 0.5] .+ 3
        pdt = DataTable("pls"; columns = vcat([Column("x$j", X[:, j]) for j in 1:5], [Column("y", y)]))
        exact = partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; nfactors = 5)
        @test exact.nfactors == 5 && exact.validation === :none
        @test vec(exact.coefficients) ≈ [1.0, 2.0, 0.0, -1.0, 0.5] atol = 1e-8
        @test exact.intercept ≈ [3.0] atol = 1e-8
        @test exact.fitted ≈ reshape(y, :, 1) atol = 1e-8
        @test sum(exact.y_percent) ≈ 100 atol = 1e-8
        @test sum(exact.x_percent) ≈ 100 atol = 1e-8
        @test mean(exact.vip .^ 2) ≈ 1.0 atol = 1e-8                                       # VIP identity
        @test exact.x_scores' * exact.x_scores ≈ Diagonal(diag(exact.x_scores' * exact.x_scores)) atol = 1e-8
        noisy = DataTable("pn"; columns = vcat([Column("x$j", X[:, j]) for j in 1:5], [Column("y", y .+ 0.3 .* randn(rngp, m))]))
        cv = partial_least_squares(noisy, :y, [Symbol("x$j") for j in 1:5]; seed = 1, folds = 7)
        @test cv.validation === :kfold && length(cv.root_mean_press) == 5 && 1 <= cv.nfactors <= 5
        @test cv.nfactors == argmin(cv.root_mean_press)
        loo = partial_least_squares(noisy, :y, [Symbol("x$j") for j in 1:5]; validation = :loo)
        @test length(loo.root_mean_press) == 5
        simpls = partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; nfactors = 5, method = :simpls)
        @test vec(simpls.coefficients) ≈ [1.0, 2.0, 0.0, -1.0, 0.5] atol = 1e-6
        one_n = partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; nfactors = 1)
        one_s = partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; nfactors = 1, method = :simpls)
        @test one_n.y_percent[1] ≈ one_s.y_percent[1] atol = 1e-6                           # first factor agrees
        multi = partial_least_squares(DataTable("m2"; columns = vcat([Column("x$j", X[:, j]) for j in 1:5],
                                                                       [Column("y1", y), Column("y2", X * [0.0, 1.0, 1.0, 0.0, 0.0])])),
                                      [:y1, :y2], [Symbol("x$j") for j in 1:5]; nfactors = 5)
        @test size(multi.coefficients) == (5, 2)
        @test multi.coefficients[:, 2] ≈ [0.0, 1.0, 1.0, 0.0, 0.0] atol = 1e-8
        @test_throws ArgumentError partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; nfactors = 9)
        @test_throws ArgumentError partial_least_squares(pdt, :y, [Symbol("x$j") for j in 1:5]; method = :nope, nfactors = 2)
    end

    @testset "platform helpers: correlation limits, canonical tests, history, k-means SDs" begin
        m2 = multivariate(dt, [:a, :b, :c]; level = 0.9)
        r = cor(a, b); tt = r * sqrt((n - 2) / (1 - r^2))
        @test m2.probability[1, 2] ≈ 2 * ccdf(TDist(n - 2), abs(tt))
        @test isnan(m2.probability[1, 1]) && m2.level == 0.9
        zq = quantile(Normal(), 0.95)
        @test m2.lower[1, 2] ≈ tanh(atanh(r) - zq / sqrt(n - 3))
        @test m2.upper[1, 2] ≈ tanh(atanh(r) + zq / sqrt(n - 3))
        @test m2.lower[1, 2] < r < m2.upper[1, 2]
        @test_throws ArgumentError multivariate(dt, [:a, :b]; level = 1.5)
        # two groups: Wilks, Pillai, Hotelling-Lawley and Roy reduce to one F; ρ₁² is the R² of the indicator on X
        grp = [i <= 60 ? "lo" : "hi" for i in 1:n]
        d2 = DataTable("d2"; columns = [Column("g", grp), Column("a", a .+ 1.5 .* (grp .== "hi")), Column("b", b),
                                        Column("c", c)])
        dr = discriminant(d2, :g, [:a, :b, :c])
        ct = canonical_tests(dr); mt = manova_tests(dr)
        λ1 = dr.canonical_eigenvalues[1]
        @test length(ct.likelihood_ratio) == 1 && ct.num_df[1] == 3 && ct.den_df[1] ≈ n - 4
        @test ct.likelihood_ratio[1] ≈ 1 / (1 + λ1) && ct.approx_f[1] ≈ λ1 * (n - 4) / 3
        @test [t.test for t in mt] == ["Wilks' Lambda", "Pillai's Trace", "Hotelling-Lawley", "Roy's Max Root"]
        @test all(t.approx_f ≈ ct.approx_f[1] for t in mt) && all(t.prob_f ≈ ct.prob_f[1] for t in mt)
        @test mt[2].value ≈ dr.canonical_correlations[1]^2 && mt[3].value ≈ λ1
        ind = Float64.(grp .== "hi"); Xd = hcat(ones(n), d2["a"], b, c)
        β = Xd \ ind
        r2 = 1 - sum(abs2, ind .- Xd * β) / sum(abs2, ind .- mean(ind))
        @test dr.canonical_correlations[1]^2 ≈ r2 atol = 1e-10
        @test dr.actual == [i <= 60 ? 2 : 1 for i in 1:n]                                  # levels sort as hi, lo
        # three groups: sequential Canonical Details tests with the CANDISC degrees of freedom
        g3 = vcat(fill("A", 40), fill("B", 40), fill("C", 40))
        d3 = DataTable("d3"; columns = [Column("g", g3), Column("a", a .+ 2 .* (g3 .== "B")),
                                        Column("b", b .+ 2 .* (g3 .== "C")), Column("c", c)])
        c3 = canonical_tests(discriminant(d3, :g, [:a, :b, :c]))
        @test c3.num_df == [6.0, 2.0] && c3.den_df ≈ [230.0, 116.0]
        @test c3.likelihood_ratio[2] ≈ 1 / (1 + discriminant(d3, :g, [:a, :b, :c]).canonical_eigenvalues[2])
        @test all(0 .<= c3.prob_f .<= 1)
        # clustering history on a 1-D set with an unambiguous merge order (single linkage)
        h1 = DataTable("h"; columns = [Column("x", [0.0, 1.0, 5.0, 6.5, 20.0])])
        hc1 = hierarchical_cluster(h1, [:x]; method = :single, nclusters = 2, standardize = false)
        hist = clustering_history(hc1)
        @test hist.nclusters == [4, 3, 2, 1]
        @test hist.leader == [1, 3, 1, 1] && hist.joiner == [2, 4, 3, 5]
        @test hist.distance ≈ [1.0, 1.5, 4.0, 13.5]
        hl = clustering_history(hc1; labels = ["p", "q", "r", "s", "t"])
        @test hl.leader[1] == "p" && hl.joiner[4] == "t"
        km2 = kmeans_cluster(dt, [:a, :b]; nclusters = 2, seed = 3)
        @test size(km2.stds) == (2, 2)
        c1 = km2.assignment .== 1
        @test km2.stds[1, 1] ≈ std(a[c1]) && km2.stds[1, 2] ≈ std(b[c1])
    end
end
