# ---------------------------------------------------------------------------
# Fit Model — Standard Least Squares (P2 item 4, part 2)
#
# Observed (string table, samples): effect grammar `a`, `a * b`, `b[a]`
# (nested), attributes `& RS`, `& Random`, `& Mixture`; macros Full Factorial,
# Factorial to Degree, Polynomial to Degree, Response Surface; reports
# Summary of Fit (RSquare, RSquare Adj, Root Mean Square Error, Mean of
# Response, Observations), Analysis of Variance (Model / Error / C. Total),
# Parameter Estimates (Term, Estimate, Std Error, t Ratio, Prob>|t|),
# Effect Tests (Source, Nparm, DF, Sum of Squares, F Ratio, Prob > F),
# Sequential (Type 1) Tests, Lack Of Fit (Lack Of Fit / Pure Error / Total
# Error, Max RSq), Expanded Estimates ("for a nominal effect with k levels
# the Parameter Estimates table contains k-1 parameters, the Expanded
# Estimates table all k levels" — effect coding), Effect Summary (LogWorth,
# FDR LogWorth), Least Squares Means ("other regressors set to neutral
# values"), Zeroed / Biased / Singularity Details, Press, Studentized
# Residuals, Hats, Cook's D. The sums of squares of an Effect Test are the
# increase in SSE when the effect's columns leave the model (the reference's
# effect test; equals Type III under effect coding); Sequential adds effects
# in order. Center Polynomials centres the continuous pieces of polynomial
# (continuous × continuous) terms by their means (Inferred). Random and
# Mixture attributes are rejected for now.
# ---------------------------------------------------------------------------

# Effect specification -----------------------------------------------------------

"""
    Effect(terms, nest, attributes)

One model effect: crossed `terms` (a column may repeat, `x*x`), optional
nesting columns (`b[a]`) and attributes (`:rs`, `:random`, `:mixture`).
Build with `parse_effect("a*b")`, `parse_effect("b[a]")`, `parse_effect("x & RS")`.
"""
struct Effect
    terms::Vector{Symbol}
    nest::Vector{Symbol}
    attributes::Vector{Symbol}
end

Effect(t::Symbol) = Effect([t], Symbol[], Symbol[])

effect_label(e::Effect) =
    join(String.(e.terms), "*") * (isempty(e.nest) ? "" : "[" * join(String.(e.nest), ",") * "]")

function _strip_colref(s::AbstractString)
    t = strip(s)
    startswith(t, ":") && (t = strip(t[2:end]))
    if startswith(t, "\"")
        chars = collect(String(t))
        name, next = QFData._lexstring(chars, 1)
        next == length(chars) && chars[next] == 'n' ||
            throw(ArgumentError("A quoted effect column must end in \"n."))
        isempty(name) && throw(ArgumentError("Empty column name in an effect."))
        return Symbol(name)
    end
    t = strip(t)
    isempty(t) && throw(ArgumentError("Empty column name in an effect."))
    return Symbol(t)
end

# Split the small effect grammar only outside quoted column names. Reuse the
# formula lexer's string rules (JSL and emitted C-style escapes), so an escaped
# quote or literal-string segment cannot turn a name's operators into syntax.
function _effect_split(s::AbstractString, delimiter::Char)
    chars = collect(String(s))
    parts = String[]
    start = i = 1
    while i <= length(chars)
        if chars[i] == '"'
            _, i = QFData._lexstring(chars, i)
        else
            if chars[i] == delimiter
                push!(parts, String(chars[start:i-1]))
                start = i + 1
            end
            i += 1
        end
    end
    push!(parts, String(chars[start:end]))
    return parts
end

function parse_effect(s::AbstractString)
    parts = _effect_split(s, '&')
    main = strip(parts[1])
    attrs = Symbol[Symbol(lowercase(replace(strip(a), " " => ""))) for a in parts[2:end]]
    nest = Symbol[]
    nested = _effect_split(main, '[')
    if length(nested) > 1
        length(nested) == 2 || throw(ArgumentError("Unbalanced '[' in effect \"$s\"."))
        tail = _effect_split(nested[2], ']')
        length(tail) == 2 && isempty(strip(tail[2])) ||
            throw(ArgumentError("Unbalanced '[' in effect \"$s\"."))
        main = strip(nested[1])
        nest = Symbol[_strip_colref(x) for x in _effect_split(tail[1], ',')]
    end
    isempty(main) && throw(ArgumentError("Effect \"$s\" has no term."))
    terms = Symbol[_strip_colref(x) for x in _effect_split(main, '*')]
    return Effect(terms, nest, attrs)
end
parse_effect(e::Effect) = e
parse_effect(s::Symbol) = Effect(s)

# Reference macros ---------------------------------------------------------------

"""
    effects_full_factorial(cols) / effects_factorial_to_degree(cols, d) / effects_polynomial_to_degree(cols, d) / effects_response_surface(cols)

The reference Fit Model macros, returning effect strings.
"""
function effects_factorial_to_degree(cols, d::Integer)
    names = String.(string.(collect(cols)))
    out = String[]
    for size in 1:min(d, length(names))
        for combo in _combinations(length(names), size)
            push!(out, join(names[combo], "*"))
        end
    end
    return out
end
effects_full_factorial(cols) = effects_factorial_to_degree(cols, length(collect(cols)))
function effects_polynomial_to_degree(cols, d::Integer)
    out = String[]
    for c in cols, p in 1:d
        push!(out, join(fill(string(c), p), "*"))
    end
    return out
end
function effects_response_surface(cols)
    names = String.(string.(collect(cols)))
    out = String[n * " & RS" for n in names]
    for i in eachindex(names), j in i:length(names)
        push!(out, names[i] * "*" * names[j])
    end
    return out
end
function _combinations(n::Int, k::Int)
    out = Vector{Int}[]
    k == 0 && return [Int[]]
    function rec(start, chosen)
        if length(chosen) == k
            push!(out, copy(chosen)); return
        end
        for i in start:n
            push!(chosen, i); rec(i + 1, chosen); pop!(chosen)
        end
    end
    rec(1, Int[])
    return out
end

# Design -------------------------------------------------------------------------

struct Piece
    col::Symbol
    kind::Symbol      # :cont, :nom, :nest
    index::Int        # coded column (1..k-1) for :nom, level for :nest
    centered::Bool
end

struct DesignColumn
    name::String
    effect::Int
    pieces::Vector{Piece}
end

struct ColumnInfo
    name::Symbol
    continuous::Bool
    levels::Vector{String}
    mean::Float64
    label::String          # term label; a coded column reads "name(low,high)"
end
ColumnInfo(name::Symbol, continuous::Bool, levels::Vector{String}, mean::Float64) =
    ColumnInfo(name, continuous, levels, mean, String(name))

function _piece_value(pc::Piece, info::ColumnInfo, v)
    if pc.kind === :cont
        x = Float64(v)
        return pc.centered ? x - info.mean : x
    elseif pc.kind === :nom
        s = string(v)
        i = findfirst(==(s), info.levels)
        i === nothing && return NaN
        return i == length(info.levels) ? -1.0 : (i == pc.index ? 1.0 : 0.0)
    end
    return string(v) == info.levels[pc.index] ? 1.0 : 0.0
end

function _center_num(x::Float64)
    abs(x) < 1e-12 && return "0"
    s = @sprintf("%.5f", abs(x))
    s = replace(s, r"0+$" => "")
    s = replace(s, r"\.$" => "")
    return s
end

function _design_columns(effs::Vector{Effect}, infos::Dict{Symbol,ColumnInfo}, center::Bool)
    cols = DesignColumn[]
    for (ei, e) in enumerate(effs)
        ncont = count(t -> infos[t].continuous, e.terms)
        blocks = Vector{Tuple{String,Piece}}[]
        for t in e.terms
            info = infos[t]
            if info.continuous
                centered = center && ncont >= 2
                lbl = if centered && isfinite(info.mean) && abs(info.mean) > 1e-12 && info.label == String(t)
                    sign_str = info.mean >= 0 ? "-" : "+"
                    "($(info.label)$(sign_str)$(_center_num(info.mean)))"
                else
                    info.label
                end
                push!(blocks, [(lbl, Piece(t, :cont, 0, centered))])
            else
                k = length(info.levels)
                k >= 2 || throw(ArgumentError("Nominal column $t has fewer than 2 levels."))
                push!(blocks, [("$(t)[$(info.levels[i])]", Piece(t, :nom, i, false)) for i in 1:(k - 1)])
            end
        end
        nestblocks = Vector{Tuple{String,Piece}}[]
        for nc in e.nest
            info = infos[nc]
            info.continuous && throw(ArgumentError("Nesting column $nc must be nominal."))
            push!(nestblocks, [("($(nc)=$(info.levels[i]))", Piece(nc, :nest, i, false)) for i in eachindex(info.levels)])
        end
        for combo in Iterators.product(blocks...), ncombo in Iterators.product(nestblocks...)
            name = join(first.(collect(combo)), "*") * join(first.(collect(ncombo)), "")
            pieces = vcat(Piece[last(c) for c in combo], Piece[last(c) for c in ncombo])
            push!(cols, DesignColumn(name, ei, pieces))
        end
    end
    return cols
end

function _design_matrix(cols::Vector{DesignColumn}, infos, values::Dict{Symbol,Vector{Any}}, n::Int)
    X = ones(n, length(cols) + 1)
    for (j, dc) in enumerate(cols), i in 1:n
        v = 1.0
        for pc in dc.pieces
            v *= _piece_value(pc, infos[pc.col], values[pc.col][i])
        end
        X[i, j + 1] = v
    end
    return X
end

# Least squares with sequential column selection: a column is retained only
# if it raises the rank of the columns before it (so later terms that are
# linear functions of earlier ones are the ones zeroed, as in the reference).
function _rank(X::AbstractMatrix{Float64})
    size(X, 2) == 0 && return 0
    F = LinearAlgebra.qr(X, LinearAlgebra.ColumnNorm())
    d = abs.(LinearAlgebra.diag(F.R))
    tol = max(size(X)...) * eps(Float64) * max(d[1], eps(Float64))
    return count(>(tol), d)
end

function _ls(X::Matrix{Float64}, y::Vector{Float64})
    p = size(X, 2)
    retained = Int[]
    for j in 1:p
        _rank(X[:, vcat(retained, j)]) > length(retained) && push!(retained, j)
    end
    β = zeros(p)
    xtx_inv = zeros(0, 0)
    if !isempty(retained)
        Xr = X[:, retained]
        β[retained] = Xr \ y
        xtx_inv = LinearAlgebra.inv(LinearAlgebra.Symmetric(Xr' * Xr))
    end
    resid = y .- X * β
    return (rank = length(retained), sse = sum(abs2, resid), beta = β, resid = resid,
            retained = retained, xtx_inv = xtx_inv)
end

# Result structs ---------------------------------------------------------------------

Base.@kwdef struct EffectTest
    source::String
    nparm::Int
    df::Int
    ss::Float64
    f::Float64
    p::Float64
end

Base.@kwdef struct LackOfFit
    df_lof::Int
    ss_lof::Float64
    ms_lof::Float64
    df_pure::Int
    ss_pure::Float64
    ms_pure::Float64
    df_total::Int
    ss_total::Float64
    f::Float64
    p::Float64
    max_rsq::Float64
end

Base.@kwdef struct ExpandedEstimate
    term::String
    estimate::Float64
    stderr::Float64
    tstat::Float64
    pvalue::Float64
end

Base.@kwdef struct EffectSummaryRow
    source::String
    logworth::Float64
    pvalue::Float64
    fdr_logworth::Float64
    fdr_pvalue::Float64
    effect_index::Int = 0
end

"""Partial-regression coordinates for an effect, adjusted for all other effects.

For a single design column the x coordinate keeps that column's units and
mean. For a multi-parameter effect it is the response's projection onto the
additional model space, shifted to the response mean. The plotted residuals
are exactly the full model residuals in either representation.
"""
Base.@kwdef struct EffectLeveragePlot
    source::String
    x::Vector{Float64}
    y::Vector{Float64}
    center_x::Float64
    center_y::Float64
    slope::Float64
    ss_x::Float64
    df::Int
    p::Float64
end

"""
    FitModelResult

The reference Fit Model (Standard Least Squares) reports as plain fields:
Summary of Fit, Analysis of Variance, Parameter Estimates (with `zeroed`
flags), Effect Tests, Sequential Tests, Lack Of Fit (`nothing` without
replicates), Expanded Estimates, Effect Summary, and the row diagnostics
(fitted, residuals, leverage, studentized residuals, Cook's D, Press).
`design` carries what `predict` and `lsmeans` need.
"""
Base.@kwdef struct ResponseSurfaceResult
    factors::Vector{Symbol}
    linear::Vector{Float64}
    quadratic::Matrix{Float64}        # upper-triangular raw coefficients (diag = b_ii, off-diag = b_ij)
    singular::Bool
    critical_values::Vector{Float64}  # empty when singular
    solution_type::String             # "Minimum", "Maximum", "SaddlePoint", or ""
    outside_range::Bool
    predicted_at_solution::Float64
    eigenvalues::Vector{Float64}      # descending
    eigenvectors::Matrix{Float64}     # k × k, rows = factors, cols = eigenvectors
end

Base.@kwdef struct FitModelResult
    response::Symbol
    effects::Vector{Effect}
    effect_labels::Vector{String}
    n::Int
    rank::Int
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
    aicc::Float64
    bic::Float64
    terms::Vector{String}
    estimate::Vector{Float64}
    stderr::Vector{Float64}
    tstat::Vector{Float64}
    pvalue::Vector{Float64}
    ci_low::Vector{Float64}
    ci_high::Vector{Float64}
    zeroed::Vector{Bool}
    effect_tests::Vector{EffectTest}
    sequential_tests::Vector{EffectTest}
    lack_of_fit::Union{Nothing,LackOfFit}
    expanded::Vector{ExpandedEstimate}
    effect_summary::Vector{EffectSummaryRow}
    effect_leverage::Vector{EffectLeveragePlot}
    fitted::Vector{Float64}
    residuals::Vector{Float64}
    leverage::Vector{Float64}
    studentized::Vector{Float64}
    cooks_d::Vector{Float64}
    press::Float64
    press_rmse::Float64
    rows::Vector{Int}
    warnings::Vector{String}
    design::Any
    # Parameter Estimates extras (NaN where not defined: intercept VIF, zeroed terms)
    vif::Vector{Float64} = Float64[]
    lsv::Vector{Float64} = Float64[]
    lsn::Vector{Float64} = Float64[]
    adj_power::Vector{Float64} = Float64[]
    durbin_watson::Float64 = NaN
    durbin_watson_p::Float64 = NaN
    autocorrelation::Float64 = NaN
    externally_studentized::Vector{Float64} = Float64[]
    uncoded_estimate::Vector{Float64} = Float64[]
    response_surface::Union{Nothing,ResponseSurfaceResult} = nothing
end

# Exact lower-tail p-value Prob<DW via Imhof (1961) on N' A N where N spans null(X').
function _durbin_watson_pvalue(X_ret::AbstractMatrix{Float64}, d::Float64)
    n, r = size(X_ret)
    (isfinite(d) && n > r + 1 && n <= 400) || return NaN
    F = LinearAlgebra.svd(X_ret; full = true)
    N = @view F.U[:, (r + 1):n]
    m = n - r
    # Compute B = N' * A * N where A is the first-difference tridiagonal matrix:
    # (A v)_i = (v_i - v_{i-1}) + (v_i - v_{i+1}) => N' A N = (D N)' (D N)
    DN = diff(N; dims = 1)
    ev = LinearAlgebra.eigvals(LinearAlgebra.Symmetric(DN' * DN))
    shifts = ev .- d
    function integrand(u::Float64)
        u == 0.0 && return 0.5 * sum(shifts)
        th = 0.0
        lrho = 0.0
        @inbounds for s in shifts
            su = s * u
            th += 0.5 * atan(su)
            lrho += 0.25 * log1p(su * su)
        end
        return sin(th) / (u * exp(lrho))
    end
    M_pts = 400
    h = (pi / 2) / M_pts
    acc = integrand(0.0)
    @inbounds for j in 1:(M_pts - 1)
        t = j * h
        u = tan(t)
        du = 1.0 / (cos(t)^2)
        val = integrand(u) * du
        if isfinite(val)
            acc += (isodd(j) ? 4.0 : 2.0) * val
        end
    end
    return clamp(0.5 - ((h / 3.0) * acc) / pi, 0.0, 1.0)
end

function _response_surface_analysis(effs::Vector{Effect}, cols::Vector{DesignColumn},
                                    infos::Dict{Symbol,ColumnInfo}, values::Dict{Symbol,Vector{Any}},
                                    est::Vector{Float64}, zeroed::AbstractVector{Bool})
    rs_vars = Symbol[]
    for e in effs
        if length(e.terms) == 1 && isempty(e.nest) && (:rs in e.attributes)
            v = e.terms[1]
            if infos[v].continuous && !(v in rs_vars)
                push!(rs_vars, v)
            end
        end
    end
    k = length(rs_vars)
    k >= 2 || return nothing
    idx = Dict{Symbol,Int}(v => i for (i, v) in enumerate(rs_vars))
    mu = Float64[infos[v].mean for v in rs_vars]
    b = zeros(Float64, k)
    B_sym = zeros(Float64, k, k)
    Q_upper = zeros(Float64, k, k)
    c0 = (!isempty(est) && !zeroed[1] && isfinite(est[1])) ? est[1] : 0.0
    for (j, dc) in enumerate(cols)
        zeroed[j + 1] && continue
        coef = est[j + 1]
        isfinite(coef) || continue
        pcs = dc.pieces
        if length(pcs) == 1 && pcs[1].kind === :cont && haskey(idx, pcs[1].col)
            b[idx[pcs[1].col]] = coef
        elseif length(pcs) == 2 && pcs[1].kind === :cont && pcs[2].kind === :cont &&
               haskey(idx, pcs[1].col) && haskey(idx, pcs[2].col)
            i1, i2 = idx[pcs[1].col], idx[pcs[2].col]
            lo, hi = minmax(i1, i2)
            Q_upper[lo, hi] = coef
            if i1 == i2
                B_sym[i1, i1] = coef
            else
                B_sym[i1, i2] = 0.5 * coef
                B_sym[i2, i1] = 0.5 * coef
            end
        end
    end
    eg = LinearAlgebra.eigen(LinearAlgebra.Symmetric(B_sym))
    ord = sortperm(eg.values; rev = true)
    evals = eg.values[ord]
    evecs = eg.vectors[:, ord]
    max_ev = maximum(abs, evals; init = 0.0)
    singular = max_ev <= 1e-12 || any(ev -> abs(ev) <= 1e-10 * max_ev, evals)
    crit = Float64[]
    sol_type = ""
    outside = false
    yhat = NaN
    if !singular
        crit = mu .- 0.5 .* (B_sym \ b)
        dx = crit .- mu
        yhat = c0 + LinearAlgebra.dot(b, crit) + LinearAlgebra.dot(dx, B_sym * dx)
        if all(>(0.0), evals)
            sol_type = "Minimum"
        elseif all(<(0.0), evals)
            sol_type = "Maximum"
        else
            sol_type = "SaddlePoint"
        end
        for (i, v) in enumerate(rs_vars)
            xs = Float64[Float64(val) for val in values[v] if val isa Real && isfinite(val)]
            if !isempty(xs)
                lo, hi = extrema(xs)
                if crit[i] < lo - 1e-9 || crit[i] > hi + 1e-9
                    outside = true
                    break
                end
            end
        end
    end
    return ResponseSurfaceResult(
        factors = rs_vars,
        linear = b,
        quadratic = Q_upper,
        singular = singular,
        critical_values = crit,
        solution_type = sol_type,
        outside_range = outside,
        predicted_at_solution = yhat,
        eigenvalues = evals,
        eigenvectors = evecs,
    )
end

# Parameter Power for a one-degree-of-freedom test with observed F ratio `F`.
# Reference "Power Calculations": delta^2 = SS(H)/n, so n*delta^2/sigma^2 = F.
# The least significant number solves alpha = 1 - ProbF(N*delta^2/sigma^2, 1, N - dfR - 1)
# over real N; the adjusted power uses the bias-corrected noncentrality
# max(0, lambda*(dfe - 2)/dfe - 1).
function _parameter_power(F::Float64, n::Int, dfe::Int; alpha::Float64 = 0.05)
    (isfinite(F) && F > 0 && dfe > 0) || return (lsn = NaN, adj_power = NaN)
    params = n - dfe
    ratio = F / n
    g(N) = N * ratio - Distributions.quantile(Distributions.FDist(1, N - params), 1 - alpha)
    lo = params + 1e-6
    hi = Float64(max(n, params + 1))
    lsn = NaN
    if g(lo) < 0
        while g(hi) < 0 && hi < 1e12
            hi *= 2
        end
        if g(hi) >= 0
            for _ in 1:200
                mid = (lo + hi) / 2
                g(mid) < 0 ? (lo = mid) : (hi = mid)
                hi - lo <= 1e-10 * hi && break
            end
            lsn = (lo + hi) / 2
        end
    end
    crit = Distributions.quantile(Distributions.FDist(1, dfe), 1 - alpha)
    lam = max(0.0, F * (dfe - 2) / dfe - 1)
    pow = lam > 0 ? Distributions.ccdf(Distributions.NoncentralF(1, dfe, lam), crit) : alpha
    return (lsn = lsn, adj_power = pow)
end

struct _Design
    columns::Vector{DesignColumn}
    infos::Dict{Symbol,ColumnInfo}
    beta::Vector{Float64}
    cov::Matrix{Float64}          # covariance of the retained coefficients, in full index space (NaN rows/cols for zeroed)
    retained::Vector{Int}
    used::Vector{Symbol}
    values::Dict{Symbol,Vector{Any}}
end

# Fitting ---------------------------------------------------------------------------

# A continuous column with the Coding property enters the model on its coded
# scale: low -> -1, high -> +1.
function _coded(col, x::Float64)
    cd = get_property(col, Coding)
    return cd === nothing ? x : (x - (cd.low + cd.high) / 2) / ((cd.high - cd.low) / 2)
end

_coding_number(x::Float64) = isinteger(x) ? string(Int(x)) : string(x)

function _column_values(dt::DataTable, c::Symbol, rows::Vector{Int}, continuous::Bool)
    col = column(dt, c)
    data = col.data
    return Any[continuous ? _coded(col, Float64(data[i])) : data[i] for i in rows]
end

# Shared model frame: complete, non-excluded rows, column typing, effect-coded design.
function _model_frame(dt::DataTable, effs::Vector{Effect}; required::Vector{Symbol} = Symbol[],
                      center::Bool = true)
    used = unique(vcat([vcat(e.terms, e.nest) for e in effs]...))
    for c in vcat(required, used)
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
    end
    iscont = Dict{Symbol,Bool}(c => (modeling_type(column(dt, c)) === :Continuous &&
                                    data_type(column(dt, c)) === :Numeric) for c in used)
    rows = Int[]
    for i in 1:n_rows(dt)
        # Exclusion affects estimation without changing source values or row IDs.
        # Selection and visibility are display states, so neither restricts a fit.
        dt.row_states.excluded[i] && continue
        ok = true
        for c in required
            w = column(dt, c).data[i]
            if w === missing || (w isa Real && !isfinite(w))
                ok = false; break
            end
        end
        ok || continue
        for c in used
            w = column(dt, c).data[i]
            if w === missing || (iscont[c] && !(w isa Real && isfinite(w)))
                ok = false; break
            end
        end
        ok && push!(rows, i)
    end
    n = length(rows)
    n >= 2 || throw(ArgumentError("The model needs at least 2 complete, non-excluded rows, got $n."))
    values = Dict{Symbol,Vector{Any}}(c => _column_values(dt, c, rows, iscont[c]) for c in used)
    infos = Dict{Symbol,ColumnInfo}()
    for c in used
        if iscont[c]
            xs = Float64[Float64(v) for v in values[c]]
            # Inferred: a coded column is already centered at its midpoint, so
            # polynomial centering does not shift it again by the sample mean.
            cd = get_property(column(dt, c), Coding)
            infos[c] = cd === nothing ? ColumnInfo(c, true, String[], mean(xs)) :
                       ColumnInfo(c, true, String[], 0.0, string(c, "(", _coding_number(cd.low), ",", _coding_number(cd.high), ")"))
        else
            raw = unique(values[c])
            lv = try
                sort(raw)
            catch
                sort(string.(raw))
            end
            levels = String[string(l) for l in lv]
            # Value Order puts its listed levels first, in that order.
            vo = get_property(column(dt, c), ValueOrder)
            if vo !== nothing
                listed = String[l for l in vo.order if l in levels]
                levels = vcat(listed, String[l for l in levels if !(l in listed)])
            end
            infos[c] = ColumnInfo(c, false, levels, NaN)
        end
    end
    cols = _design_columns(effs, infos, center)
    X = _design_matrix(cols, infos, values, n)
    terms = vcat(["Intercept"], [dc.name for dc in cols])
    return (rows = rows, n = n, values = values, infos = infos, cols = cols, X = X, terms = terms,
            used = used, iscont = iscont)
end

"""
    fit_model(dt, y, effects; level = 0.95, center_polynomials = true) -> FitModelResult

Standard least squares for response `y` and `effects` given as effect
strings (`"a"`, `"a*b"`, `"b[a]"`, `"x*x"`, `"x & RS"`), symbols or
`Effect`s. Continuous columns are those with modeling type `:Continuous` and
numeric data; every other column is nominal (sorted levels, effect coding).
Excluded rows and rows with a missing value in the response or any used column
are omitted. Returned row indices always refer to the original table.
"""
function fit_model(dt::DataTable, y::Union{Symbol,AbstractString}, effects;
                   level::Real = 0.95, center_polynomials::Bool = true)
    level = _check_level(level)
    effs = Effect[parse_effect(e) for e in effects]
    isempty(effs) && throw(ArgumentError("Fit Model needs at least one effect."))
    yname = Symbol(y)
    has_column(dt, yname) || throw(ArgumentError("Unknown response column $yname."))
    for e in effs
        (:random in e.attributes) && throw(ArgumentError("Random effects (\"& Random\") are not supported yet."))
        (:mixture in e.attributes) && throw(ArgumentError("Mixture effects (\"& Mixture\") are not supported yet."))
    end
    ycol = column(dt, yname)
    (modeling_type(ycol) === :Continuous && data_type(ycol) === :Numeric) ||
        throw(ArgumentError("The response $yname must be a continuous numeric column."))
    mf = _model_frame(dt, effs; required = [yname], center = center_polynomials)
    yname in mf.used && throw(ArgumentError("The response cannot also be an effect."))
    rows, n, values, infos, cols, X, terms, used = mf.rows, mf.n, mf.values, mf.infos, mf.cols, mf.X, mf.terms, mf.used
    yv = Float64[Float64(ycol.data[i]) for i in rows]
    p = size(X, 2)
    ls = _ls(X, yv)
    r = ls.rank
    sse = ls.sse
    gm = mean(yv)
    sst = sum((yv .- gm) .^ 2)
    ssm = sst - sse
    dfm = r - 1
    dfe = n - r
    dft = n - 1
    msm = dfm > 0 ? ssm / dfm : NaN
    mse = dfe > 0 ? sse / dfe : NaN
    F = (dfm > 0 && dfe > 0 && mse > 0) ? msm / mse : NaN
    pF = isfinite(F) ? Distributions.ccdf(Distributions.FDist(dfm, dfe), F) : NaN
    warnings = String[]
    retained = ls.retained
    zeroed = trues(p)
    zeroed[retained] .= false
    any(zeroed) && push!(warnings, "Some terms are zeroed: they are linear functions of other terms (see Singularity Details).")
    # covariance of retained coefficients
    cov = fill(NaN, p, p)
    if r > 0 && dfe > 0
        cov[retained, retained] = ls.xtx_inv .* mse
    end
    se = Float64[zeroed[j] ? NaN : sqrt(max(cov[j, j], 0.0)) for j in 1:p]
    est = ls.beta
    tdist = dfe > 0 ? Distributions.TDist(dfe) : nothing
    tstat = Float64[isnan(se[j]) || se[j] == 0 ? NaN : est[j] / se[j] for j in 1:p]
    pval = Float64[isnan(tstat[j]) || tdist === nothing ? NaN : 2 * Distributions.ccdf(tdist, abs(tstat[j])) for j in 1:p]
    q = tdist === nothing ? NaN : Distributions.quantile(tdist, 1 - (1 - level) / 2)
    # VIF: diagonal of the inverse correlation matrix of the non-intercept columns,
    # computed on the same (centered-polynomial) coding as the fit.
    vif = fill(NaN, p)
    lsv = Float64[isfinite(q) ? q * se[j] : NaN for j in 1:p]
    lsn = fill(NaN, p)
    adjpow = fill(NaN, p)
    q05 = tdist === nothing ? NaN : Distributions.quantile(tdist, 0.975)
    if r > 0 && dfe > 0
        for (k, j) in enumerate(retained)
            xj = view(X, :, j)
            ssx = sum(abs2, xj .- mean(xj))
            ssx > 1e-12 * max(sum(abs2, xj), 1.0) && (vif[j] = ls.xtx_inv[k, k] * ssx)
            lsv[j] = q05 * se[j]
            pw = _parameter_power(tstat[j]^2, n, dfe)
            lsn[j] = pw.lsn
            adjpow[j] = pw.adj_power
        end
    end
    # leverage and row diagnostics
    lev = zeros(n)
    if r > 0 && dfe > 0
        Xr = X[:, retained]
        Vinv = cov[retained, retained] ./ mse
        lev = vec(sum((Xr * Vinv) .* Xr; dims = 2))
    end
    resid = ls.resid
    rmse = isfinite(mse) ? sqrt(mse) : NaN
    stud = Float64[(isfinite(rmse) && rmse > 0 && lev[i] < 1) ? resid[i] / (rmse * sqrt(1 - lev[i])) : NaN for i in 1:n]
    ext_stud = Float64[(dfe > 1 && isfinite(stud[i]) && stud[i]^2 < dfe) ?
                       stud[i] * sqrt((dfe - 1) / (dfe - stud[i]^2)) : NaN for i in 1:n]
    cook = Float64[(isfinite(mse) && mse > 0 && lev[i] < 1) ? resid[i]^2 * lev[i] / (r * mse * (1 - lev[i])^2) : NaN for i in 1:n]
    # Uncoded (natural-scale, uncentered) parameter estimates when any continuous factor
    # uses Coding or polynomial centering.
    has_coding = any(c -> mf.iscont[c] && get_property(column(dt, c), Coding) !== nothing, used)
    uncoded = if has_coding || center_polynomials
        raw_vals = Dict{Symbol,Vector{Any}}(c => Any[mf.iscont[c] ? Float64(column(dt, c).data[i]) : column(dt, c).data[i] for i in rows] for c in used)
        raw_infos = Dict{Symbol,ColumnInfo}(c => (mf.iscont[c] ? ColumnInfo(c, true, String[], 0.0) : infos[c]) for c in used)
        raw_cols = _design_columns(effs, raw_infos, false)
        X_raw = _design_matrix(raw_cols, raw_infos, raw_vals, n)
        size(X_raw, 2) == p ? _ls(X_raw, yv).beta : copy(est)
    else
        copy(est)
    end
    press_terms = Float64[lev[i] < 1 ? (resid[i] / (1 - lev[i]))^2 : NaN for i in 1:n]
    press = any(isnan, press_terms) ? NaN : sum(press_terms)
    # effect tests
    etests = EffectTest[]
    eleverage = EffectLeveragePlot[]
    for (ei, e) in enumerate(effs)
        ecols = Int[j + 1 for (j, dc) in enumerate(cols) if dc.effect == ei]
        keep = setdiff(1:p, ecols)
        red = _ls(X[:, keep], yv)
        ss = red.sse - sse
        df = r - red.rank
        fe = (df > 0 && isfinite(mse) && mse > 0) ? (ss / df) / mse : NaN
        pe = isfinite(fe) ? Distributions.ccdf(Distributions.FDist(df, dfe), fe) : NaN
        push!(etests, EffectTest(source = effect_label(e), nparm = length(ecols), df = df, ss = ss, f = fe, p = pe))
        # Frisch-Waugh-Lovell: remove the *other* effects from both axes.
        # Plotting raw predictor vs response would not reproduce the effect
        # test whenever the design columns are correlated.
        if df > 0
            if length(ecols) == 1
                rawx = X[:, only(ecols)]
                xr = _ls(X[:, keep], rawx).resid
                cx = mean(rawx)
                ssx = sum(abs2, xr)
                slope = dot(xr, red.resid) / ssx
            else
                xr = red.resid .- resid
                cx = gm
                ssx = sum(abs2, xr)
                slope = 1.0
            end
            if ssx > 0 && isfinite(ssx)
                push!(eleverage, EffectLeveragePlot(source = effect_label(e), x = xr .+ cx,
                    y = red.resid .+ gm, center_x = cx, center_y = gm,
                    slope = slope, ss_x = ssx, df = df, p = pe))
            end
        end
    end
    # sequential tests
    stests = EffectTest[]
    prev_sse = sst
    prev_rank = 1
    keep = Int[1]
    for (ei, e) in enumerate(effs)
        ecols = Int[j + 1 for (j, dc) in enumerate(cols) if dc.effect == ei]
        append!(keep, ecols)
        cur = _ls(X[:, keep], yv)
        ss = prev_sse - cur.sse
        df = cur.rank - prev_rank
        fe = (df > 0 && isfinite(mse) && mse > 0) ? (ss / df) / mse : NaN
        pe = isfinite(fe) ? Distributions.ccdf(Distributions.FDist(df, dfe), fe) : NaN
        push!(stests, EffectTest(source = effect_label(e), nparm = length(ecols), df = df, ss = ss, f = fe, p = pe))
        prev_sse = cur.sse; prev_rank = cur.rank
    end
    # lack of fit: pure error from replicate rows (identical values of every used column)
    lof = nothing
    if dfe > 0
        groups = Dict{Any,Vector{Int}}()
        for i in 1:n
            key = Tuple(values[c][i] for c in used)
            push!(get!(groups, key, Int[]), i)
        end
        sspure = 0.0
        dfpure = 0
        for (_, idx) in groups
            length(idx) > 1 || continue
            m = mean(yv[idx])
            sspure += sum((yv[idx] .- m) .^ 2)
            dfpure += length(idx) - 1
        end
        dflof = dfe - dfpure
        if dfpure > 0 && dflof > 0
            sslof = sse - sspure
            flof = (sslof / dflof) / (sspure / dfpure)
            lof = LackOfFit(df_lof = dflof, ss_lof = sslof, ms_lof = sslof / dflof, df_pure = dfpure,
                            ss_pure = sspure, ms_pure = sspure / dfpure, df_total = dfe, ss_total = sse,
                            f = flof, p = Distributions.ccdf(Distributions.FDist(dflof, dfpure), flof),
                            max_rsq = sst > 0 ? 1 - sspure / sst : NaN)
        end
    end
    # expanded estimates: nominal main effects get their last level
    expanded = ExpandedEstimate[]
    for (ei, e) in enumerate(effs)
        (length(e.terms) == 1 && isempty(e.nest) && !infos[e.terms[1]].continuous) || continue
        ecols = Int[j + 1 for (j, dc) in enumerate(cols) if dc.effect == ei]
        for j in ecols
            push!(expanded, ExpandedEstimate(term = terms[j], estimate = est[j], stderr = se[j], tstat = tstat[j], pvalue = pval[j]))
        end
        info = infos[e.terms[1]]
        if any(j -> zeroed[j], ecols)
            push!(expanded, ExpandedEstimate(term = "$(e.terms[1])[$(info.levels[end])]", estimate = NaN, stderr = NaN, tstat = NaN, pvalue = NaN))
        else
            c = -ones(length(ecols))
            estl = -sum(est[ecols])
            v = c' * cov[ecols, ecols] * c
            sel = v >= 0 ? sqrt(v) : NaN
            tl = sel > 0 ? estl / sel : NaN
            push!(expanded, ExpandedEstimate(term = "$(e.terms[1])[$(info.levels[end])]", estimate = estl, stderr = sel,
                                             tstat = tl, pvalue = (isnan(tl) || tdist === nothing) ? NaN : 2 * Distributions.ccdf(tdist, abs(tl))))
        end
    end
    # effect summary with FDR (Benjamini-Hochberg) LogWorth
    ps = Float64[t.p for t in etests]
    m = length(ps)
    fdr = fill(NaN, m)
    finite = findall(isfinite, ps)
    if !isempty(finite)
        ord = sort(finite; by = i -> ps[i])
        mm = length(ord)
        running = 1.0
        for (rk, i) in Iterators.reverse(collect(enumerate(ord)))
            running = min(running, ps[i] * mm / rk)
            fdr[i] = running
        end
    end
    summary = EffectSummaryRow[EffectSummaryRow(source = etests[i].source, logworth = isfinite(ps[i]) ? -log10(max(ps[i], 1e-300)) : NaN,
                                                pvalue = ps[i], fdr_logworth = isfinite(fdr[i]) ? -log10(max(fdr[i], 1e-300)) : NaN,
                                                fdr_pvalue = fdr[i], effect_index = i) for i in 1:m]
    sort!(summary; by = s -> isfinite(s.logworth) ? -s.logworth : Inf)
    # Gaussian maximum likelihood counts the fitted variance as a parameter.
    # SLS AICc/BIC include the normal log-likelihood constant.
    k = r + 1
    neg2ll = sse > 0 ? n * (log(2pi) + 1 + log(sse / n)) : -Inf
    aicc = n > k + 1 ? neg2ll + 2k + 2k * (k + 1) / (n - k - 1) : NaN
    bic = neg2ll + k * log(n)
    design = _Design(cols, infos, est, cov, retained, used, values)
    dw_val = (n > 1 && sse > 0) ? sum(abs2, diff(resid)) / sse : NaN
    dw_p = isfinite(dw_val) ? _durbin_watson_pvalue(@view(X[:, retained]), dw_val) : NaN
    rs_res = _response_surface_analysis(effs, cols, infos, values, est, zeroed)
    return FitModelResult(response = yname, effects = effs, effect_labels = effect_label.(effs), n = n, rank = r,
                          level = level, df_model = dfm, df_error = dfe, df_total = dft, ss_model = ssm,
                          ss_error = sse, ss_total = sst, ms_model = msm, ms_error = mse, f = F, p = pF,
                          rsquare = sst > 0 ? ssm / sst : NaN,
                          adj_rsquare = (sst > 0 && dfe > 0) ? 1 - mse / (sst / dft) : NaN,
                          rmse = rmse, mean_response = gm, aicc = aicc, bic = bic,
                          terms = terms, estimate = est, stderr = se,
                          tstat = tstat, pvalue = pval, ci_low = est .- q .* se, ci_high = est .+ q .* se,
                          zeroed = collect(zeroed), effect_tests = etests, sequential_tests = stests,
                          lack_of_fit = lof, expanded = expanded, effect_summary = summary,
                          effect_leverage = eleverage, fitted = yv .- resid,
                          residuals = resid, leverage = lev, studentized = stud, cooks_d = cook, press = press,
                          press_rmse = isfinite(press) ? sqrt(press / n) : NaN, rows = rows, warnings = warnings,
                          design = design, vif = vif, lsv = lsv, lsn = lsn, adj_power = adjpow,
                          durbin_watson = dw_val,
                          durbin_watson_p = dw_p,
                          autocorrelation = (n > 1 && sse > 0) ? sum(resid[2:end] .* resid[1:end-1]) / sse : NaN,
                          externally_studentized = ext_stud,
                          uncoded_estimate = uncoded,
                          response_surface = rs_res)
end

"""
    combined_effect_summary(fits) -> Vector{EffectSummaryRow}

Combined multi-response Effect Summary using Fisher's combined p-value
(`-2 ∑ ln(p_k) ~ χ²_{2m}`) across responses that share an effect, plus
Benjamini-Hochberg FDR LogWorth.
"""
function combined_effect_summary(fits::AbstractVector{FitModelResult})
    isempty(fits) && return EffectSummaryRow[]
    length(fits) == 1 && return copy(fits[1].effect_summary)
    ordered_sources = String[]
    source_ps = Dict{String,Vector{Float64}}()
    source_idx = Dict{String,Int}()
    for f in fits
        for row in f.effect_summary
            if !haskey(source_ps, row.source)
                push!(ordered_sources, row.source)
                source_ps[row.source] = Float64[]
                source_idx[row.source] = row.effect_index
            end
            isfinite(row.pvalue) && push!(source_ps[row.source], clamp(row.pvalue, 1e-300, 1.0))
        end
    end
    m = length(ordered_sources)
    comb_ps = Float64[]
    for src in ordered_sources
        ps = source_ps[src]
        if isempty(ps)
            push!(comb_ps, NaN)
        elseif length(ps) == 1
            push!(comb_ps, ps[1])
        else
            stat = -2.0 * sum(log, ps)
            push!(comb_ps, Distributions.ccdf(Distributions.Chisq(2 * length(ps)), stat))
        end
    end
    fdr = fill(NaN, m)
    finite = findall(isfinite, comb_ps)
    if !isempty(finite)
        ord = sort(finite; by = i -> comb_ps[i])
        mm = length(ord)
        running = 1.0
        for (rk, i) in Iterators.reverse(collect(enumerate(ord)))
            running = min(running, comb_ps[i] * mm / rk)
            fdr[i] = running
        end
    end
    out = EffectSummaryRow[
        EffectSummaryRow(
            source = ordered_sources[i],
            logworth = isfinite(comb_ps[i]) ? -log10(max(comb_ps[i], 1e-300)) : NaN,
            pvalue = comb_ps[i],
            fdr_logworth = isfinite(fdr[i]) ? -log10(max(fdr[i], 1e-300)) : NaN,
            fdr_pvalue = fdr[i],
            effect_index = source_idx[ordered_sources[i]],
        ) for i in 1:m
    ]
    sort!(out; by = s -> isfinite(s.logworth) ? -s.logworth : Inf)
    return out
end

function _formula_col_expr(name::Symbol)
    s = String(name)
    return occursin(r"[^A-Za-z0-9_]", s) ? ":\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"") * "\"n" : ":" * s
end

"""
    prediction_formula(fit, dt) -> String

Build a valid QFData formula string reproducing `fit`'s predicted values on `dt`.
"""
function prediction_formula(fit::FitModelResult, dt::DataTable)
    d = fit.design
    parts = String[@sprintf("%.10g", d.beta[1])]
    for (j, dc) in enumerate(d.columns)
        b = d.beta[j + 1]
        (fit.zeroed[j + 1] || !isfinite(b) || b == 0.0) && continue
        factors = String[]
        for pc in dc.pieces
            info = d.infos[pc.col]
            cref = _formula_col_expr(pc.col)
            if info.continuous
                cd = has_column(dt, pc.col) ? get_property(column(dt, pc.col), Coding) : nothing
                base = if cd !== nothing
                    mid = (cd.low + cd.high) / 2
                    half = (cd.high - cd.low) / 2
                    "(($cref - $(@sprintf("%.10g", mid))) / $(@sprintf("%.10g", half)))"
                else
                    cref
                end
                if pc.centered && isfinite(info.mean) && info.mean != 0.0
                    push!(factors, "($base - $(@sprintf("%.10g", info.mean)))")
                else
                    push!(factors, base)
                end
            elseif pc.kind === :nom
                lvl = replace(info.levels[pc.index], "\\" => "\\\\", "\"" => "\\\"")
                last_lvl = replace(last(info.levels), "\\" => "\\\\", "\"" => "\\\"")
                push!(factors, "If($cref == \"$lvl\", 1, If($cref == \"$last_lvl\", -1, 0))")
            else
                lvl = replace(info.levels[pc.index], "\\" => "\\\\", "\"" => "\\\"")
                push!(factors, "If($cref == \"$lvl\", 1, 0)")
            end
        end
        term = isempty(factors) ? "1" : join(factors, " * ")
        push!(parts, (b >= 0 ? " + " : " - ") * @sprintf("%.10g", abs(b)) * " * " * term)
    end
    return join(parts)
end

# Prediction and LSMeans -----------------------------------------------------------------

"""
    predict(fit, dt) -> Vector{Float64}

Predicted response for every row of `dt` using the fitted coding; rows with
a missing value or an unknown nominal level get `NaN`.
"""
function GLM.predict(fit::FitModelResult, dt::DataTable)
    d = fit.design
    nrows = n_rows(dt)
    out = fill(NaN, nrows)
    for i in 1:nrows
        x = 1.0 * d.beta[1]
        ok = true
        for (j, dc) in enumerate(d.columns)
            v = 1.0
            for pc in dc.pieces
                raw = column(dt, pc.col).data[i]
                if raw === missing || (d.infos[pc.col].continuous && !(raw isa Real && isfinite(raw)))
                    ok = false; break
                end
                info = d.infos[pc.col]
                v *= _piece_value(pc, info, info.continuous ? _coded(column(dt, pc.col), Float64(raw)) : raw)
            end
            ok || break
            isnan(v) && (ok = false; break)
            x += v * d.beta[j + 1]
        end
        ok && (out[i] = x)
    end
    return out
end

"""
    LSMeansTable / lsmeans(fit, effect)

Least squares means of a nominal effect (main effect or nominal-only
crossing without nesting): the prediction at each level with the other
regressors at neutral values (continuous at their means, other nominal
effects at zero), its standard error, and the raw mean of the response at
that level.
"""
Base.@kwdef struct LSMeansTable
    effect::String
    levels::Vector{String}
    lsmean::Vector{Float64}
    stderr::Vector{Float64}
    mean::Vector{Float64}
    n::Vector{Int}
    rows::Vector{Vector{Float64}}      # the x-vectors, for differences
    df::Int
    mse::Float64
end

function _effect_index(fit::FitModelResult, effect)
    lab = effect isa Effect ? effect_label(effect) : effect isa Symbol ? String(effect) : String(effect)
    ei = findfirst(==(lab), fit.effect_labels)
    ei === nothing && throw(ArgumentError("Effect \"$lab\" is not in the model: $(join(fit.effect_labels, ", "))."))
    return ei
end

function lsmeans(fit::FitModelResult, effect)
    ei = _effect_index(fit, effect)
    e = fit.effects[ei]
    d = fit.design
    isempty(e.nest) || throw(ArgumentError("LSMeans for nested effects are not supported yet."))
    all(t -> !d.infos[t].continuous, e.terms) ||
        throw(ArgumentError("LSMeans need a nominal effect; \"$(effect_label(e))\" has a continuous term."))
    any(fit.zeroed) && throw(ArgumentError("LSMeans are not available when terms are zeroed."))
    levelsets = [d.infos[t].levels for t in e.terms]
    labels = String[]
    xs = Vector{Float64}[]
    # neutral evaluation of one piece given the current level assignment of the effect's columns
    for combo in Iterators.product(levelsets...)
        assign = Dict{Symbol,String}(t => combo[i] for (i, t) in enumerate(e.terms))
        x = zeros(length(d.beta))
        x[1] = 1.0
        for (j, dc) in enumerate(d.columns)
            v = 1.0
            for pc in dc.pieces
                info = d.infos[pc.col]
                if pc.kind === :cont
                    v *= pc.centered ? 0.0 : info.mean
                elseif pc.kind === :nom
                    v *= haskey(assign, pc.col) ? _piece_value(pc, info, assign[pc.col]) : 0.0
                else
                    v *= haskey(assign, pc.col) ? _piece_value(pc, info, assign[pc.col]) : 1 / length(info.levels)
                end
            end
            x[j + 1] = v
        end
        push!(labels, join(combo, ","))
        push!(xs, x)
    end
    lsm = Float64[LinearAlgebra.dot(x, d.beta) for x in xs]
    se = Float64[sqrt(max(x' * d.cov * x, 0.0)) for x in xs]
    # raw means per combination
    yv = fit.fitted .+ fit.residuals
    means = Float64[]
    ns = Int[]
    tvals = [d.values[t] for t in e.terms]
    for combo in Iterators.product(levelsets...)
        idx = [i for i in 1:fit.n if all(string(tvals[k][i]) == combo[k] for k in eachindex(e.terms))]
        push!(means, isempty(idx) ? NaN : mean(yv[idx]))
        push!(ns, length(idx))
    end
    return LSMeansTable(effect = effect_label(e), levels = labels, lsmean = lsm, stderr = se, mean = means,
                        n = ns, rows = xs, df = fit.df_error, mse = fit.ms_error)
end

"""
    lsmeans_differences(fit, effect; method = :student, alpha = 0.05) -> MeansComparison

The reference "LSMeans Differences Student's t" / "LSMeans Differences Tukey
HSD" reports: comparisons of the least squares means with each standard
error of difference taken from the covariance of the estimates, connecting
letters and ordered differences.
"""
function lsmeans_differences(fit::FitModelResult, effect; method::Symbol = :student, alpha::Real = 0.05)
    method in (:student, :tukey) || throw(ArgumentError("method must be :student or :tukey, got :$method."))
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1), got $alpha."))
    lm = lsmeans(fit, effect)
    k = length(lm.levels)
    ν = lm.df
    cov = fit.design.cov
    means = lm.lsmean
    order = sortperm(means; rev = true)
    tdist = Distributions.TDist(ν)
    quant = method === :student ? Distributions.quantile(tdist, 1 - alpha / 2) :
                                  studentized_range_quantile(1 - alpha, k, ν)
    sedif(i, j) = (dx = lm.rows[i] .- lm.rows[j]; sqrt(max(dx' * cov * dx, 0.0)))
    crit(i, j) = method === :student ? quant * sedif(i, j) : quant * sedif(i, j) / sqrt(2)
    thr = zeros(k, k)
    sig = falses(k, k)
    for (oa, i) in enumerate(order), (ob, j) in enumerate(order)
        oa == ob && continue
        thr[oa, ob] = abs(means[i] - means[j]) - crit(i, j)
        sig[oa, ob] = thr[oa, ob] > 0
    end
    ls = _connecting_letters(sig)
    letters = fill("", k)
    for (oa, i) in enumerate(order)
        letters[i] = ls[oa]
    end
    comps = PairComparison[]
    for oa in 1:k, ob in (oa + 1):k
        i, j = order[oa], order[ob]
        d = means[i] - means[j]
        s = sedif(i, j)
        c = crit(i, j)
        p = method === :student ? min(1.0, 2 * Distributions.ccdf(tdist, abs(d / s))) :
                                  1 - studentized_range_cdf(abs(d / s) * sqrt(2), k, ν)
        push!(comps, PairComparison(i = i, j = j, difference = d, se = s, lower = d - c, upper = d + c, pvalue = p))
    end
    sort!(comps; by = c -> -c.difference)
    label = method === :student ? "LSMeans Differences Student's t" : "LSMeans Differences Tukey HSD"
    return MeansComparison(method = method, label = label, alpha = Float64(alpha), quantile = quant,
                           quantile_name = method === :student ? "t" : "q*", df = ν, mse = lm.mse,
                           levels = lm.levels, n = lm.n, means = means, order = order, comparisons = comps,
                           threshold = thr, threshold_min = zeros(0, 0), letters = letters, control = 0)
end
