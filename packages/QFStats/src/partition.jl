# ---------------------------------------------------------------------------
# Recursive partitioning (P3 Partition platform, Decision Tree method)
#
# Observed in the reference: Partition( Y( :y ), X( … ) ), Split Best, Prune
# Worst, Minimum Size Split ("Enter minimum number or minimum fractional
# portion"), Missing Value Rule / Informative Missing ("Imputes"), Ordinal
# Restricts Order ("consider only splits that preserve order"), "Column ^C
# has ^N levels and involves testing all ^K possible splits", Candidates
# (Term, Candidate SS | Candidate G^2, LogWorth, Cut Point), "G^2 is the
# likelihood ratio chi-square statistic", Leaf Report (Response Prob,
# Response Counts), Column Contributions (Term, Number of Splits, SS | G^2,
# Portion), Split History, Validation Portion, RSquare / Entropy RSquare,
# RMSE, Misclassification Rate, Number of Splits, N, All Rows, Leaf Label,
# Leaf Number. Inferred: the multiplicity adjustment of the p-value (the
# reference's calibrated adjustment is not reproducible from the installed
# tree) is Bonferroni by the number of candidate cuts examined; nominal
# predictors are ordered by the response mean (or the first response level's
# rate) and split along that order.
# ---------------------------------------------------------------------------

"""
    PartitionNode

One node of the tree: `id`, `parent` (0 for the root), `depth`, the training
`rows`, `n`, the `label` of the branch that leads here ("All Rows" for the
root), the response summary (`mean`, `std`, `sse` for a continuous response;
`counts`, `probs`, `neg_loglik` for a nominal one), and the split that leaves
the node: `term`, `cut` (the right branch's minimum value for continuous
predictors, the left level set for nominal ones), `left` / `right` child ids
(0 for a leaf), the split `statistic` (SS or G²), its `logworth`, the number
of `candidates` examined, the `imputes` (rows with a missing predictor routed
by the informative rule) and `missing_side` (:left / :right / :none).
"""
Base.@kwdef mutable struct PartitionNode
    id::Int
    parent::Int = 0
    depth::Int = 0
    rows::Vector{Int} = Int[]
    n::Int = 0
    label::String = "All Rows"
    mean::Float64 = NaN
    std::Float64 = NaN
    sse::Float64 = NaN
    counts::Vector{Int} = Int[]
    probs::Vector{Float64} = Float64[]
    neg_loglik::Float64 = NaN
    term::Union{Nothing,Symbol} = nothing
    cut::Any = nothing
    left::Int = 0
    right::Int = 0
    statistic::Float64 = NaN
    logworth::Float64 = NaN
    candidates::Int = 0
    imputes::Int = 0
    missing_side::Symbol = :none
end

"""
    PartitionResult

A fitted tree: the response and predictors, `kind` (`:continuous` or
`:nominal`), the response `levels`, the `nodes`, the training / validation
rows, the fit summary (`rsquare`, `rmse`, `misclassification`, each with a
validation counterpart), the `history` of (splits, rsquare,
rsquare_validation), the column `contributions`, the `leaf_of` and
`predicted` values of every row and the settings used.
"""
Base.@kwdef struct PartitionResult
    response::Symbol
    predictors::Vector{Symbol}
    kind::Symbol
    levels::Vector{String}
    nodes::Vector{PartitionNode}
    rows::Vector{Int}
    train_rows::Vector{Int}
    valid_rows::Vector{Int}
    splits::Int
    rsquare::Float64
    rsquare_validation::Float64
    rmse::Float64
    rmse_validation::Float64
    misclassification::Float64
    misclassification_validation::Float64
    history::Vector{NamedTuple{(:splits, :rsquare, :rsquare_validation),Tuple{Int,Float64,Float64}}}
    contributions::Vector{NamedTuple{(:term, :splits, :statistic, :portion),Tuple{Symbol,Int,Float64,Float64}}}
    leaf_of::Vector{Int}
    predicted::Vector{Float64}
    probabilities::Matrix{Float64}
    minimum_size::Int
    validation_portion::Float64
    missing_rule::Symbol
    ordinal_restricts_order::Bool
    criterion::Symbol
end

# Data preparation ---------------------------------------------------------------------------

struct _PartData
    yname::Symbol
    kind::Symbol
    levels::Vector{String}
    y::Vector{Float64}                    # value, or level index
    xnames::Vector{Symbol}
    xkind::Vector{Symbol}                 # :continuous | :nominal | :ordinal
    x::Vector{Vector{Float64}}            # value (NaN missing) or level index (0 missing)
    xlevels::Vector{Vector{String}}
end

function _part_levels(values)
    present = unique(v for v in values if v !== missing)
    ordered = try
        sort(present)
    catch
        sort(present; by = string)
    end
    return String[string(v) for v in ordered]
end

function _part_data(dt::DataTable, y, xs)
    yname = Symbol(y)
    has_column(dt, yname) || throw(ArgumentError("Unknown column $yname."))
    xnames = Symbol[Symbol(c) for c in xs]
    isempty(xnames) && throw(ArgumentError("Partition needs at least one X column."))
    for c in xnames
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
        c == yname && throw(ArgumentError("The response cannot be a predictor."))
    end
    ycol = column(dt, yname)
    n = n_rows(dt)
    ycont = data_type(ycol) === :Numeric && modeling_type(ycol) === :Continuous
    rows = Int[i for i in 1:n if ycol.data[i] !== missing && (!ycont || (ycol.data[i] isa Real && isfinite(ycol.data[i])))]
    isempty(rows) && throw(ArgumentError("The response has no values."))
    levels = ycont ? String[] : _part_levels(ycol.data[rows])
    (!ycont && length(levels) < 2) && throw(ArgumentError("A nominal response needs at least two levels."))
    yv = ycont ? Float64[Float64(ycol.data[i]) for i in rows] :
         Float64[findfirst(==(string(ycol.data[i])), levels) for i in rows]
    xkind = Symbol[]; x = Vector{Float64}[]; xlev = Vector{String}[]
    for c in xnames
        col = column(dt, c)
        if data_type(col) === :Numeric && modeling_type(col) === :Continuous
            push!(xkind, :continuous)
            push!(x, Float64[(col.data[i] isa Real && isfinite(col.data[i])) ? Float64(col.data[i]) : NaN for i in rows])
            push!(xlev, String[])
        else
            lv = _part_levels(col.data[rows])
            push!(xkind, modeling_type(col) === :Ordinal ? :ordinal : :nominal)
            push!(x, Float64[col.data[i] === missing ? 0.0 : findfirst(==(string(col.data[i])), lv) for i in rows])
            push!(xlev, lv)
        end
    end
    return _PartData(yname, ycont ? :continuous : :nominal, levels, yv, xnames, xkind, x, xlev), rows
end

# Node summaries ------------------------------------------------------------------------------

function _summarize!(node::PartitionNode, d::_PartData)
    idx = node.rows
    node.n = length(idx)
    if d.kind === :continuous
        yv = d.y[idx]
        node.mean = isempty(yv) ? NaN : mean(yv)
        node.std = length(yv) > 1 ? std(yv) : NaN
        node.sse = isempty(yv) ? 0.0 : sum(abs2, yv .- node.mean)
    else
        L = length(d.levels)
        counts = zeros(Int, L)
        for i in idx
            counts[Int(d.y[i])] += 1
        end
        node.counts = counts
        node.probs = node.n > 0 ? counts ./ node.n : fill(NaN, L)
        node.neg_loglik = -sum(c > 0 ? c * log(c / node.n) : 0.0 for c in counts)
    end
    return node
end

# Split statistic of a two-way partition of the rows (SS between for continuous Y, G² for nominal Y).
function _split_statistic(d::_PartData, left::Vector{Int}, right::Vector{Int}, parent::PartitionNode)
    nl = length(left); nr = length(right)
    (nl == 0 || nr == 0) && return NaN, NaN
    if d.kind === :continuous
        ml = mean(d.y[left]); mr = mean(d.y[right])
        ss = nl * (ml - parent.mean)^2 + nr * (mr - parent.mean)^2
        sse = sum(abs2, d.y[left] .- ml) + sum(abs2, d.y[right] .- mr)
        n = nl + nr
        p = if n - 2 <= 0
            1.0
        elseif sse <= 0
            0.0
        else
            Distributions.ccdf(Distributions.FDist(1, n - 2), ss / (sse / (n - 2)))
        end
        return ss, p
    end
    L = length(d.levels)
    cl = zeros(Int, L); cr = zeros(Int, L)
    for i in left
        cl[Int(d.y[i])] += 1
    end
    for i in right
        cr[Int(d.y[i])] += 1
    end
    n = nl + nr
    g2 = 0.0
    for k in 1:L
        tot = cl[k] + cr[k]
        tot == 0 && continue
        el = nl * tot / n; er = nr * tot / n
        cl[k] > 0 && (g2 += 2 * cl[k] * log(cl[k] / el))
        cr[k] > 0 && (g2 += 2 * cr[k] * log(cr[k] / er))
    end
    df = count(>(0), cl .+ cr) - 1
    p = df >= 1 ? Distributions.ccdf(Distributions.Chisq(df), max(g2, 0.0)) : 1.0
    return g2, p
end

_logworth(p::Real, m::Integer) = -log10(max(min(p * max(m, 1), 1.0), 1e-300))

struct _Candidate
    term::Int
    statistic::Float64
    logworth::Float64
    cut::Any
    left::Vector{Int}
    right::Vector{Int}
    imputes::Int
    missing_side::Symbol
    candidates::Int
end

_cut_label(d::_PartData, j::Int, cut, side::Symbol) =
    d.xkind[j] === :continuous ?
        (side === :left ? "$(d.xnames[j])<$(cut)" : "$(d.xnames[j])>=$(cut)") :
        "$(d.xnames[j])(" * join(side === :left ? cut : [l for l in d.xlevels[j] if !(l in cut)], ", ") * ")"

# Best split of `node` on predictor `j`, or nothing.
function _best_split(d::_PartData, node::PartitionNode, j::Int, min_size::Int, missing_rule::Symbol,
                     restrict_order::Bool)
    idx = node.rows
    xv = d.x[j]
    best = nothing
    examined = 0
    if d.xkind[j] === :continuous
        present = Int[i for i in idx if !isnan(xv[i])]
        missing_rows = Int[i for i in idx if isnan(xv[i])]
        length(present) >= 2 * min_size || return nothing
        order = sort(present; by = i -> xv[i])
        vals = xv[order]
        for k in 2:length(order)
            vals[k] == vals[k - 1] && continue
            nl = k - 1; nr = length(order) - nl
            (nl < min_size || nr < min_size) && continue
            examined += 1
            left = order[1:nl]; right = order[k:end]
            cut = vals[k]
            if isempty(missing_rows) || missing_rule === :exclude
                stat, p = _split_statistic(d, left, right, node)
                cand = (stat, p, left, right, 0, :none)
            else
                sl, pl = _split_statistic(d, vcat(left, missing_rows), right, node)
                sr, pr = _split_statistic(d, left, vcat(right, missing_rows), node)
                cand = (isfinite(sl) && (!isfinite(sr) || sl >= sr)) ?
                       (sl, pl, vcat(left, missing_rows), right, length(missing_rows), :left) :
                       (sr, pr, left, vcat(right, missing_rows), length(missing_rows), :right)
            end
            if best === nothing || cand[1] > best[1]
                best = (cand..., cut)
            end
        end
        best === nothing && return nothing
        stat, p, left, right, imputes, side, cut = best
        return _Candidate(j, stat, _logworth(p, examined), cut, left, right, imputes, side, examined)
    end
    # nominal / ordinal predictor: levels present (missing = its own level when informative)
    lv = d.xlevels[j]
    groups = Dict{Int,Vector{Int}}()
    for i in idx
        code = Int(xv[i])
        (code == 0 && missing_rule === :exclude) && continue
        push!(get!(groups, code, Int[]), i)
    end
    codes = collect(keys(groups))
    length(codes) >= 2 || return nothing
    ordered = if d.xkind[j] === :ordinal && restrict_order
        sort(codes)
    else
        score(c) = d.kind === :continuous ? mean(d.y[groups[c]]) : count(==(1.0), d.y[groups[c]]) / length(groups[c])
        sort(codes; by = score)
    end
    for k in 1:(length(ordered) - 1)
        left = reduce(vcat, (groups[c] for c in ordered[1:k]))
        right = reduce(vcat, (groups[c] for c in ordered[(k + 1):end]))
        (length(left) < min_size || length(right) < min_size) && continue
        examined += 1
        stat, p = _split_statistic(d, left, right, node)
        if best === nothing || stat > best[1]
            leftset = String[c == 0 ? "missing" : lv[c] for c in ordered[1:k]]
            imputes = haskey(groups, 0) ? length(groups[0]) : 0
            side = haskey(groups, 0) ? (0 in ordered[1:k] ? :left : :right) : :none
            best = (stat, p, left, right, imputes, side, leftset)
        end
    end
    best === nothing && return nothing
    stat, p, left, right, imputes, side, leftset = best
    return _Candidate(j, stat, _logworth(p, examined), leftset, left, right, imputes, side, examined)
end

"""
    partition_candidates(res, dt, node_id) -> Vector{NamedTuple}

The Candidates report of one node: for every predictor its best split (Term, Candidate SS or
Candidate G^2, LogWorth, Cut Point).
"""
function partition_candidates(res::PartitionResult, dt::DataTable, node_id::Integer)
    d, rows = _part_data(dt, res.response, res.predictors)
    node = res.nodes[node_id]
    local_node = PartitionNode(id = node.id, rows = Int[findfirst(==(r), rows) for r in node.rows])
    _summarize!(local_node, d)
    out = NamedTuple{(:term, :statistic, :logworth, :cut, :candidates),Tuple{Symbol,Float64,Float64,Any,Int}}[]
    for j in eachindex(d.xnames)
        c = _best_split(d, local_node, j, res.minimum_size, res.missing_rule, res.ordinal_restricts_order)
        c === nothing && continue
        push!(out, (term = d.xnames[j], statistic = c.statistic, logworth = c.logworth, cut = c.cut,
                    candidates = c.candidates))
    end
    sort!(out; by = c -> -c.logworth)
    return out
end

# Fit summary over training / validation rows --------------------------------------------------

function _route(nodes::Vector{PartitionNode}, d::_PartData, i::Int)
    node = nodes[1]
    while node.left != 0
        j = findfirst(==(node.term), d.xnames)
        xv = d.x[j][i]
        go_left = if d.xkind[j] === :continuous
            isnan(xv) ? (node.missing_side === :left) : xv < node.cut
        else
            lab = xv == 0 ? "missing" : d.xlevels[j][Int(xv)]
            lab in node.cut
        end
        node = nodes[go_left ? node.left : node.right]
    end
    return node.id
end

function _fit_summary(d::_PartData, nodes::Vector{PartitionNode}, leaf_of::Vector{Int}, sel::Vector{Int}, nleaves::Int)
    isempty(sel) && return NaN, NaN, NaN
    if d.kind === :continuous
        yv = d.y[sel]
        pred = Float64[nodes[leaf_of[i]].mean for i in sel]
        sse = sum(abs2, yv .- pred)
        sst = sum(abs2, yv .- mean(yv))
        r2 = sst > 0 ? 1 - sse / sst : NaN
        rmse = length(sel) > nleaves ? sqrt(sse / (length(sel) - nleaves)) : NaN
        return r2, rmse, NaN
    end
    L = length(d.levels)
    base = zeros(Int, L)
    for i in sel
        base[Int(d.y[i])] += 1
    end
    nll0 = -sum(c > 0 ? c * log(c / length(sel)) : 0.0 for c in base)
    nll = 0.0; mis = 0
    for i in sel
        p = nodes[leaf_of[i]].probs
        k = Int(d.y[i])
        nll -= log(max(p[k], 1e-300))
        argmax(p) == k || (mis += 1)
    end
    r2 = nll0 > 0 ? 1 - nll / nll0 : NaN
    return r2, NaN, mis / length(sel)
end

function _assemble(d::_PartData, rows::Vector{Int}, nodes::Vector{PartitionNode}, train::Vector{Int},
                   valid::Vector{Int}, history, min_size::Int, portion::Float64, missing_rule::Symbol,
                   restrict::Bool, criterion::Symbol)
    n = length(d.y)
    leaf_of = Int[_route(nodes, d, i) for i in 1:n]
    leaves = [nd for nd in nodes if nd.left == 0]
    nleaves = length(leaves)
    splits = length(nodes) - nleaves
    r2, rmse, mis = _fit_summary(d, nodes, leaf_of, train, nleaves)
    r2v, rmsev, misv = _fit_summary(d, nodes, leaf_of, valid, nleaves)
    hist = copy(history)
    push!(hist, (splits = splits, rsquare = r2, rsquare_validation = r2v))
    # column contributions
    tot = sum(nd.statistic for nd in nodes if nd.left != 0; init = 0.0)
    contrib = NamedTuple{(:term, :splits, :statistic, :portion),Tuple{Symbol,Int,Float64,Float64}}[]
    for t in d.xnames
        used = [nd for nd in nodes if nd.left != 0 && nd.term == t]
        s = sum(nd.statistic for nd in used; init = 0.0)
        push!(contrib, (term = t, splits = length(used), statistic = s, portion = tot > 0 ? s / tot : 0.0))
    end
    L = max(length(d.levels), 1)
    predicted = d.kind === :continuous ? Float64[nodes[leaf_of[i]].mean for i in 1:n] :
                Float64[argmax(nodes[leaf_of[i]].probs) for i in 1:n]
    probs = d.kind === :continuous ? zeros(n, 0) :
            Float64[nodes[leaf_of[i]].probs[k] for i in 1:n, k in 1:L]
    return PartitionResult(response = d.yname, predictors = d.xnames, kind = d.kind, levels = d.levels, nodes = nodes,
                           rows = rows, train_rows = rows[train], valid_rows = rows[valid], splits = splits,
                           rsquare = r2, rsquare_validation = r2v, rmse = rmse, rmse_validation = rmsev,
                           misclassification = mis, misclassification_validation = misv, history = hist,
                           contributions = contrib, leaf_of = leaf_of, predicted = predicted, probabilities = probs,
                           minimum_size = min_size, validation_portion = portion, missing_rule = missing_rule,
                           ordinal_restricts_order = restrict, criterion = criterion)
end

# Growing ------------------------------------------------------------------------------------------

function _split_best!(nodes::Vector{PartitionNode}, d::_PartData, min_size::Int, missing_rule::Symbol,
                      restrict::Bool, criterion::Symbol)
    best = nothing; best_node = 0
    for nd in nodes
        nd.left == 0 || continue
        nd.n >= 2 * min_size || continue
        for j in eachindex(d.xnames)
            c = _best_split(d, nd, j, min_size, missing_rule, restrict)
            c === nothing && continue
            better = best === nothing ? true :
                     criterion === :statistic ?
                     (c.statistic > best.statistic || (c.statistic == best.statistic && c.logworth > best.logworth)) :
                     (c.logworth > best.logworth || (c.logworth == best.logworth && c.statistic > best.statistic))
            if better
                best = c; best_node = nd.id
            end
        end
    end
    best === nothing && return false
    parent = nodes[best_node]
    parent.term = d.xnames[best.term]; parent.cut = best.cut; parent.statistic = best.statistic
    parent.logworth = best.logworth; parent.candidates = best.candidates; parent.imputes = best.imputes
    parent.missing_side = best.missing_side
    l = PartitionNode(id = length(nodes) + 1, parent = parent.id, depth = parent.depth + 1, rows = best.left,
                      label = _cut_label(d, best.term, best.cut, :left))
    r = PartitionNode(id = length(nodes) + 2, parent = parent.id, depth = parent.depth + 1, rows = best.right,
                      label = _cut_label(d, best.term, best.cut, :right))
    _summarize!(l, d); _summarize!(r, d)
    parent.left = l.id; parent.right = r.id
    push!(nodes, l); push!(nodes, r)
    return true
end

"""
    partition(dt, y, xs; splits = 0, minimum_size = 5, validation_portion = 0, seed = nothing,
              validation_rows = nothing, missing_rule = :informative, ordinal_restricts_order = true,
              criterion = :significance) -> PartitionResult

Decision tree by `splits` Split Best steps: every leaf × predictor candidate is scored by the
LogWorth of its best cut (continuous response: F test of the between-group SS; nominal response:
the G² likelihood ratio chi-square), Bonferroni-adjusted by the number of cuts examined, and the
split with the largest LogWorth is taken. `minimum_size` (a count, or a fraction of the rows when
< 1) bounds each child; `validation_portion` holds out a seeded random share; missing predictor
values follow the informative rule (sent to the better side, counted as Imputes) or are excluded;
ordinal predictors split in level order when `ordinal_restricts_order`. `validation_rows` (table row
numbers) replaces the random holdout; `criterion = :statistic` picks the split by the largest SS / G²
instead of the largest LogWorth (the reference's Maximize Split Statistic).
"""
function partition(dt::DataTable, y, xs; splits::Integer = 0, minimum_size::Real = 5, validation_portion::Real = 0.0,
                   seed = nothing, validation_rows = nothing, missing_rule::Symbol = :informative,
                   ordinal_restricts_order::Bool = true, criterion::Symbol = :significance)
    d, rows = _part_data(dt, y, xs)
    missing_rule in (:informative, :exclude) || throw(ArgumentError("missing_rule must be :informative or :exclude."))
    criterion in (:significance, :statistic) || throw(ArgumentError("criterion must be :significance or :statistic."))
    0 <= validation_portion < 1 || throw(ArgumentError("validation_portion must lie in [0, 1)."))
    splits >= 0 || throw(ArgumentError("splits must be non-negative."))
    n = length(d.y)
    min_size = minimum_size < 1 ? max(1, round(Int, minimum_size * n)) : Int(minimum_size)
    min_size >= 1 || throw(ArgumentError("minimum_size must be positive."))
    if validation_rows === nothing
        rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(seed)
        perm = Random.randperm(rng, n)
        nv = round(Int, validation_portion * n)
        valid = sort(perm[1:nv]); train = sort(perm[(nv + 1):end])
    else
        vset = Set(Int.(validation_rows))
        valid = Int[k for (k, r) in enumerate(rows) if r in vset]
        train = Int[k for (k, r) in enumerate(rows) if !(r in vset)]
    end
    isempty(train) && throw(ArgumentError("No training rows."))
    root = PartitionNode(id = 1, rows = train)
    _summarize!(root, d)
    nodes = PartitionNode[root]
    history = NamedTuple{(:splits, :rsquare, :rsquare_validation),Tuple{Int,Float64,Float64}}[]
    for _ in 1:splits
        leaf_of = Int[_route(nodes, d, i) for i in 1:n]
        nleaves = count(nd -> nd.left == 0, nodes)
        r2, _, _ = _fit_summary(d, nodes, leaf_of, train, nleaves)
        r2v, _, _ = _fit_summary(d, nodes, leaf_of, valid, nleaves)
        push!(history, (splits = length(nodes) - nleaves, rsquare = r2, rsquare_validation = r2v))
        _split_best!(nodes, d, min_size, missing_rule, ordinal_restricts_order, criterion) || break
    end
    return _assemble(d, rows, nodes, train, valid, history, min_size, Float64(validation_portion), missing_rule,
                     ordinal_restricts_order, criterion)
end

"""
    prune_worst(res, dt) -> PartitionResult

Removes the split with the smallest statistic among the nodes whose children are both leaves
(the reference's Prune Worst) and recomputes the summaries.
"""
function prune_worst(res::PartitionResult, dt::DataTable)
    d, rows = _part_data(dt, res.response, res.predictors)
    rows == res.rows || throw(ArgumentError("The table rows changed since the tree was grown."))
    nodes = PartitionNode[deepcopy(nd) for nd in res.nodes]
    twigs = [nd for nd in nodes if nd.left != 0 && nodes[nd.left].left == 0 && nodes[nd.right].left == 0]
    isempty(twigs) && throw(ArgumentError("There is no split to prune."))
    worst = twigs[argmin([nd.statistic for nd in twigs])]
    drop = Set([worst.left, worst.right])
    worst.left = 0; worst.right = 0; worst.term = nothing; worst.cut = nothing
    worst.statistic = NaN; worst.logworth = NaN; worst.candidates = 0; worst.imputes = 0; worst.missing_side = :none
    kept = PartitionNode[nd for nd in nodes if !(nd.id in drop)]
    remap = Dict(nd.id => k for (k, nd) in enumerate(kept))
    for nd in kept
        nd.id = remap[nd.id]
        nd.parent = nd.parent == 0 ? 0 : remap[nd.parent]
        nd.left = nd.left == 0 ? 0 : remap[nd.left]
        nd.right = nd.right == 0 ? 0 : remap[nd.right]
    end
    train = Int[findfirst(==(r), rows) for r in res.train_rows]
    valid = Int[findfirst(==(r), rows) for r in res.valid_rows]
    return _assemble(d, rows, kept, train, valid, res.history, res.minimum_size, res.validation_portion,
                     res.missing_rule, res.ordinal_restricts_order, res.criterion)
end

"""
    leaf_report(res) -> Vector{NamedTuple}

The Leaf Report: every leaf with its `label` (the branch labels from the root joined by " & "),
`count`, and `mean` / `std` or the response `probs` / `counts`.
"""
function leaf_report(res::PartitionResult)
    out = NamedTuple{(:id, :label, :count, :mean, :std, :probs, :counts),
                     Tuple{Int,String,Int,Float64,Float64,Vector{Float64},Vector{Int}}}[]
    for nd in res.nodes
        nd.left == 0 || continue
        parts = String[]
        cur = nd
        while cur.parent != 0
            pushfirst!(parts, cur.label)
            cur = res.nodes[cur.parent]
        end
        push!(out, (id = nd.id, label = isempty(parts) ? "All Rows" : join(parts, " & "), count = nd.n,
                    mean = nd.mean, std = nd.std, probs = nd.probs, counts = nd.counts))
    end
    return out
end
