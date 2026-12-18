# ---------------------------------------------------------------------------
# Oneway: Means/Anova and Compare Means (P2 item 4, part 1)
#
# Observed report vocabulary: "Analysis of Variance" (Source / DF / Sum of
# Squares / Mean Square / F Ratio / Prob > F; Model, Error, C. Total),
# "Summary of Fit" (Rsquare, Adj Rsquare, Root Mean Square Error, Mean of
# Response, Observations), "Means for Oneway Anova" (Level, Number, Mean,
# Std Error, Lower 95%, Upper 95% — "Std Error uses a pooled estimate of
# error variance"), "Means Comparisons": "Comparisons for each pair using
# Student's t" (t, LSD), "Comparisons for all pairs using Tukey-Kramer HSD"
# (q*, HSD), "Comparisons with the best using Hsu's MCB" (d), "Comparisons
# with a control using Dunnett's Method" (|d|), the "Abs(Dif)-LSD/HSD" and
# "Mean[i]-Mean[j]∓LSD" matrices ("Positive values show pairs of means that
# are significantly different"), "Connecting Letters Report" ("Levels not
# connected by same letter are significantly different") and "Ordered
# Differences Report" (Level, -Level, Difference, Std Err Dif, Lower CL,
# Upper CL, p-Value). The letters algorithm (line/insert-absorb) is Inferred.
# ---------------------------------------------------------------------------

"""
    OnewayAnova / oneway_anova(groups; levels, level = 0.95)

One-way analysis of variance with the reference's Summary of Fit and the
pooled-error "Means for Oneway Anova" table.
"""
Base.@kwdef struct OnewayAnova
    levels::Vector{String}
    n::Vector{Int}
    means::Vector{Float64}
    std_error::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
    level::Float64
    df_model::Int
    df_error::Int
    df_total::Int
    ss_model::Float64
    ss_error::Float64
    ss_total::Float64
    ms_model::Float64
    ms_error::Float64
    f::Float64
    p::Float64
    rsquare::Float64
    adj_rsquare::Float64
    rmse::Float64
    mean_response::Float64
    n_total::Int
end

_level_names(levels, k) = levels === nothing ? string.(1:k) : String[string(l) for l in levels]

function oneway_anova(groups; levels = nothing, level::Real = 0.95)
    level = _check_level(level)
    gs = _groups(groups)
    k = length(gs)
    names = _level_names(levels, k)
    length(names) == k || throw(ArgumentError("levels must name every group."))
    ns = length.(gs)
    N = sum(ns)
    allv = vcat(gs...)
    gm = mean(allv)
    means = mean.(gs)
    ssb = sum(ns[i] * (means[i] - gm)^2 for i in 1:k)
    ssw = sum(sum((v - means[i])^2 for v in gs[i]; init = 0.0) for i in 1:k)
    sst = ssb + ssw
    dfm, dfe = k - 1, N - k
    dfe >= 1 || throw(ArgumentError("The one-way ANOVA needs more observations than groups."))
    msm = ssb / dfm
    mse = ssw / dfe
    if mse > 0
        ht = HypothesisTests.OneWayANOVATest(gs...)
        F = Float64(HypothesisTests.teststatistic(ht))
        p = Float64(HypothesisTests.pvalue(ht))
    else
        F = NaN
        p = NaN
    end
    q = Distributions.quantile(Distributions.TDist(dfe), 1 - (1 - level) / 2)
    se = Float64[sqrt(mse / ns[i]) for i in 1:k]
    return OnewayAnova(levels = names, n = ns, means = means, std_error = se,
                       lower = means .- q .* se, upper = means .+ q .* se, level = level,
                       df_model = dfm, df_error = dfe, df_total = N - 1, ss_model = ssb,
                       ss_error = ssw, ss_total = sst, ms_model = msm, ms_error = mse, f = F,
                       p = p, rsquare = sst > 0 ? ssb / sst : NaN,
                       adj_rsquare = sst > 0 ? 1 - mse / (sst / (N - 1)) : NaN,
                       rmse = sqrt(mse), mean_response = gm, n_total = N)
end

function oneway_anova(dt::DataTable, y, x; kw...)
    levels, groups = group_values(dt, y, x)
    return oneway_anova(groups; levels = levels, kw...)
end

# Compare Means -----------------------------------------------------------------

"""
    PairComparison

One row of the Ordered Differences report: level `i` minus level `j`
(indices into the comparison's `levels`), the standard error of the
difference, the confidence limits and the (method-adjusted) p-value.
"""
Base.@kwdef struct PairComparison
    i::Int
    j::Int
    difference::Float64
    se::Float64
    lower::Float64
    upper::Float64
    pvalue::Float64
end

"""
    MeansComparison / compare_means(groups; method = :tukey, alpha = 0.05, levels, control = 1)

The reference "Compare Means" methods: `:student` (each pair, Student's t,
quantile t and LSD), `:tukey` (all pairs, Tukey-Kramer HSD, quantile q*),
`:hsu` (with the best, Hsu's MCB, quantile d) and `:dunnett` (with a control,
quantile |d|). `order` lists levels by descending mean; `threshold` is the
Abs(Dif)−LSD / HSD matrix in that order (for Hsu, `threshold` holds
Mean[i]−Mean[j]−LSD against the max and `threshold_min` Mean[i]−Mean[j]+LSD
against the min); `letters` is the Connecting Letters report for Student and
Tukey; `comparisons` is the Ordered Differences report.
"""
Base.@kwdef struct MeansComparison
    method::Symbol
    label::String
    alpha::Float64
    quantile::Float64
    quantile_name::String
    df::Int
    mse::Float64
    levels::Vector{String}
    n::Vector{Int}
    means::Vector{Float64}
    order::Vector{Int}
    comparisons::Vector{PairComparison}
    threshold::Matrix{Float64}
    threshold_min::Matrix{Float64}
    letters::Vector{String}
    control::Int
end

const _COMPARE_LABELS = Dict(
    :student => ("Comparisons for each pair using Student's t", "t"),
    :tukey => ("Comparisons for all pairs using Tukey-Kramer HSD", "q*"),
    :newman_keuls => ("Comparisons for each pair stepwise using Newman-Keuls", "q"),
    :games_howell => ("Comparisons for all pairs using Games-Howell", "q*"),
    :hsu => ("Comparisons with the best using Hsu's MCB", "d"),
    :dunnett => ("Comparisons with a control using Dunnett's Method", "|d|"))

const _PAIRWISE = (:student, :tukey, :newman_keuls, :games_howell)

# Connecting letters on means sorted descending: `sig[a, b]` says whether the
# a-th and b-th largest means differ. Groups are maximal runs of mutually
# non-significant neighbours; subset groups are dropped (Inferred).
function _connecting_letters(sig::AbstractMatrix{Bool})
    k = size(sig, 1)
    groups = UnitRange{Int}[]
    for i in 1:k
        j = i
        while j < k && !sig[i, j + 1] && all(!sig[a, j + 1] for a in i:j)
            j += 1
        end
        g = i:j
        any(h -> issubset(g, h), groups) || push!(groups, g)
    end
    letters = fill("", k)
    for (gi, g) in enumerate(groups)
        ch = Char('A' + gi - 1)
        for a in g
            letters[a] *= ch
        end
    end
    return letters
end

"""
    compare_means(groups; method = :tukey, alpha = 0.05, levels, control = 1) -> MeansComparison

Methods: `:student` (each pair, t and LSD), `:tukey` (all pairs, Tukey-Kramer
HSD, q*), `:newman_keuls` (each pair stepwise: the range quantile for the
`p` means spanned, a pair counts as different only when every enclosing range
does), `:games_howell` (all pairs with unequal variances: Welch df per pair,
`quantile` is `NaN` because it varies by pair), `:hsu` (with the best, d) and
`:dunnett` (with a control, |d|).
"""
function compare_means(groups; method::Symbol = :tukey, alpha::Real = 0.05, levels = nothing,
                       control = 1)
    haskey(_COMPARE_LABELS, method) || throw(ArgumentError(
        "method must be one of $(join(sort!(collect(keys(_COMPARE_LABELS))), ", ")), got :$method."))
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1), got $alpha."))
    gs = _groups(groups)
    a = oneway_anova(gs; levels = levels, level = 1 - alpha)
    k = length(a.levels)
    k >= 2 || throw(ArgumentError("Compare Means needs at least two levels."))
    ν = a.df_error
    mse = a.ms_error
    mse > 0 || throw(ArgumentError("The error mean square is zero; comparisons are undefined."))
    ns, means = a.n, a.means
    sds = Float64[length(g) > 1 ? std(g) : NaN for g in gs]
    order = sortperm(means; rev = true)
    label, qname = _COMPARE_LABELS[method]
    se(i, j) = sqrt(mse * (1 / ns[i] + 1 / ns[j]))
    comps = PairComparison[]
    thr = zeros(k, k)
    thr_min = zeros(0, 0)
    letters = String[]
    ctrl = 0
    quant = NaN
    if method in _PAIRWISE
        tdist = Distributions.TDist(ν)
        quant = method === :student ? Distributions.quantile(tdist, 1 - alpha / 2) :
                method === :games_howell ? NaN : studentized_range_quantile(1 - alpha, k, ν)
        crit = zeros(k, k)
        pv = fill(NaN, k, k)
        sedif = zeros(k, k)
        for oa in 1:k, ob in 1:k
            oa == ob && continue
            i, j = order[oa], order[ob]
            d = abs(means[i] - means[j])
            if method === :games_howell
                vi, vj = sds[i]^2 / ns[i], sds[j]^2 / ns[j]
                s = sqrt(vi + vj)
                dfij = s^4 / (vi^2 / (ns[i] - 1) + vj^2 / (ns[j] - 1))
                crit[oa, ob] = studentized_range_quantile(1 - alpha, k, dfij) * s / sqrt(2)
                pv[oa, ob] = 1 - studentized_range_cdf(d / s * sqrt(2), k, dfij)
            else
                s = se(i, j)
                if method === :student
                    crit[oa, ob] = quant * s
                    pv[oa, ob] = min(1.0, 2 * Distributions.ccdf(tdist, d / s))
                elseif method === :tukey
                    crit[oa, ob] = quant * s / sqrt(2)
                    pv[oa, ob] = 1 - studentized_range_cdf(d / s * sqrt(2), k, ν)
                else                                  # newman_keuls: range of the p means spanned
                    p = abs(oa - ob) + 1
                    crit[oa, ob] = studentized_range_quantile(1 - alpha, p, ν) * s / sqrt(2)
                end
            end
            sedif[oa, ob] = s
            thr[oa, ob] = d - crit[oa, ob]
        end
        sig = falses(k, k)
        for oa in 1:k, ob in 1:k
            sig[oa, ob] = oa != ob && thr[oa, ob] > 0
        end
        if method === :newman_keuls                  # step-down: an inner range needs every enclosing range significant
            for span in (k - 2):-1:1, oa in 1:(k - span)
                ob = oa + span
                ((oa > 1 && !sig[oa - 1, ob]) || (ob < k && !sig[oa, ob + 1])) && (sig[oa, ob] = false)
                sig[ob, oa] = sig[oa, ob]
            end
        end
        letters_sorted = _connecting_letters(sig)
        letters = fill("", k)
        for (oa, i) in enumerate(order)
            letters[i] = letters_sorted[oa]
        end
        for oa in 1:k, ob in (oa + 1):k
            i, j = order[oa], order[ob]
            d = means[i] - means[j]
            push!(comps, PairComparison(i = i, j = j, difference = d, se = sedif[oa, ob],
                                        lower = d - crit[oa, ob], upper = d + crit[oa, ob],
                                        pvalue = pv[oa, ob]))
        end
    elseif method === :dunnett
        ctrl = control isa Integer ? Int(control) : findfirst(==(string(control)), a.levels)
        (ctrl isa Int && 1 <= ctrl <= k) || throw(ArgumentError("control must name an existing level."))
        λ = dunnett_lambdas(ns, ctrl)
        quant = dunnett_quantile(1 - alpha, λ, ν; two_sided = true)
        for (oa, i) in enumerate(order), (ob, j) in enumerate(order)
            thr[oa, ob] = abs(means[i] - means[j]) - quant * se(i, j)
        end
        for i in order
            i == ctrl && continue
            d = means[i] - means[ctrl]
            s = se(i, ctrl)
            p = 1 - dunnett_cdf(abs(d / s), λ, ν; two_sided = true)
            push!(comps, PairComparison(i = i, j = ctrl, difference = d, se = s,
                                        lower = d - quant * s, upper = d + quant * s, pvalue = p))
        end
    else # :hsu — each level against the best of the others, one-sided d per level
        thr_min = zeros(k, k)
        ds = zeros(k)
        for i in 1:k
            ds[i] = dunnett_quantile(1 - alpha, dunnett_lambdas(ns, i), ν; two_sided = false)
        end
        quant = maximum(ds)
        for (oa, i) in enumerate(order), (ob, j) in enumerate(order)
            thr[oa, ob] = (means[i] - means[j]) - ds[i] * se(i, j)      # against the max
            thr_min[oa, ob] = (means[i] - means[j]) + ds[i] * se(i, j)  # against the min
        end
        for i in order
            others = [j for j in 1:k if j != i]
            jbest = others[argmax(means[others])]
            d = means[i] - means[jbest]
            s = se(i, jbest)
            push!(comps, PairComparison(i = i, j = jbest, difference = d, se = s,
                                        lower = min(0.0, d - ds[i] * s),
                                        upper = max(0.0, d + ds[i] * s), pvalue = NaN))
        end
    end
    sort!(comps; by = c -> -c.difference)
    return MeansComparison(method = method, label = label, alpha = Float64(alpha), quantile = quant,
                           quantile_name = qname, df = ν, mse = mse, levels = a.levels, n = ns,
                           means = means, order = order, comparisons = comps, threshold = thr,
                           threshold_min = thr_min, letters = letters, control = ctrl)
end

function compare_means(dt::DataTable, y, x; kw...)
    levels, groups = group_values(dt, y, x)
    return compare_means(groups; levels = levels, kw...)
end
