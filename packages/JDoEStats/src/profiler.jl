# ---------------------------------------------------------------------------
# Profiler support (P3 Profiler / Contour Profiler): predictions with standard
# errors at arbitrary factor settings for Fit Model (Standard Least Squares)
# fits, the desirability functions and the desirability maximization.
#
# Observed in the reference: "Prediction Profiler — the change in predicted
# response as you vary one factor at a time, holding the other factors at
# their current values", Desirability Functions, Maximize Desirability,
# Maximization Options, Set Desirabilities, Save Desirabilities, Response
# Limits (Goal Maximize | Minimize | Match Target | None, Lower, Middle,
# Upper, Importance), Confidence Intervals, Default N Levels, Maximize and
# Remember / Remembered Settings, Contour Profiler (Factor, Current X,
# Contour, Current Y, Lo Limit, Hi Limit, Horizontal Factor, Vertical Factor,
# "Cannot contour, need two or more continuous factors"). Inferred: the
# piecewise-linear desirability through the default values 0.0183 / 0.5 /
# 0.9819 at Lower / Middle / Upper and the coordinate-wise grid maximization.
# ---------------------------------------------------------------------------

"""
    profile_factors(fit) -> Vector{NamedTuple}

The factors a Fit Model fit uses: `name`, `continuous`, the data `low` / `high` and `mean` for
continuous factors, the `levels` for nominal ones.
"""
function profile_factors(fit::FitModelResult; dt::Union{Nothing,DataTable} = nothing)
    d = fit.design
    out = NamedTuple{(:name, :continuous, :low, :high, :mean, :levels),
                     Tuple{Symbol,Bool,Float64,Float64,Float64,Vector{String}}}[]
    for c in d.used
        info = d.infos[c]
        if info.continuous
            if dt !== nothing && has_column(dt, c)
                col = column(dt, c)
                cd = get_property(col, Coding)
                raw = Float64[Float64(col.data[i]) for i in fit.rows if col.data[i] isa Real && isfinite(col.data[i])]
                lo = cd !== nothing ? min(cd.low, isempty(raw) ? cd.low : minimum(raw)) : minimum(raw)
                hi = cd !== nothing ? max(cd.high, isempty(raw) ? cd.high : maximum(raw)) : maximum(raw)
                mn = isempty(raw) ? (lo + hi) / 2 : mean(raw)
                push!(out, (name = c, continuous = true, low = lo, high = hi, mean = mn, levels = String[]))
            else
                v = Float64[Float64(x) for x in d.values[c] if x isa Real && isfinite(x)]
                push!(out, (name = c, continuous = true, low = minimum(v), high = maximum(v), mean = info.mean,
                            levels = String[]))
            end
        else
            push!(out, (name = c, continuous = false, low = NaN, high = NaN, mean = NaN, levels = copy(info.levels)))
        end
    end
    return out
end

"""
    predict_at(fit, settings; dt = nothing) -> (predicted, se)

The prediction and its standard error √(x' Cov x) at one factor setting (`settings` maps every
column the model uses to a value). When `dt` is supplied, continuous factors carrying a `Coding`
property are accepted on their natural scale and coded automatically.
"""
function predict_at(fit::FitModelResult, settings::AbstractDict; dt::Union{Nothing,DataTable} = nothing)
    d = fit.design
    p = length(d.beta)
    x = zeros(p)
    x[1] = 1.0
    for (j, dc) in enumerate(d.columns)
        v = 1.0
        for pc in dc.pieces
            haskey(settings, pc.col) || throw(ArgumentError("No setting for factor $(pc.col)."))
            raw = settings[pc.col]
            info = d.infos[pc.col]
            (raw === missing || (info.continuous && !(raw isa Real && isfinite(raw)))) &&
                return (NaN, NaN)
            val = (info.continuous && dt !== nothing && has_column(dt, pc.col)) ?
                  _coded(column(dt, pc.col), Float64(raw)) : raw
            v *= _piece_value(pc, info, val)
        end
        isnan(v) && return (NaN, NaN)
        x[j + 1] = v
    end
    pred = LinearAlgebra.dot(x, d.beta)
    C = d.cov
    se2 = 0.0
    for a in 1:p, b in 1:p
        (x[a] == 0 || x[b] == 0) && continue
        c = C[a, b]
        isnan(c) && continue
        se2 += x[a] * c * x[b]
    end
    return (pred, sqrt(max(se2, 0.0)))
end

"""
    desirability(value, goal; lower, middle = (lower + upper) / 2, upper, low_d = 0.0183, mid_d = 0.5,
                 high_d = 0.9819) -> Float64

The desirability of a response value under the Response Limits goal (`:maximize`, `:minimize`,
`:match_target`, `:none`): piecewise linear through (Lower, Middle, Upper) with the default
desirabilities 0.0183 / 0.5 / 0.9819 (Maximize), reversed (Minimize) or 0.0183 / 0.9819 / 0.0183
(Match Target); constant 1 for `:none`.
"""
function desirability(v::Real, goal::Symbol; lower::Real, upper::Real, middle::Real = (lower + upper) / 2,
                      low_d::Real = 0.0183, mid_d::Real = 0.5, high_d::Real = 0.9819)
    goal === :none && return 1.0
    goal in (:maximize, :minimize, :match_target) ||
        throw(ArgumentError("goal must be :maximize, :minimize, :match_target or :none."))
    lower < upper || throw(ArgumentError("lower must be below upper."))
    isfinite(v) || return NaN
    xs = (Float64(lower), Float64(middle), Float64(upper))
    ds = goal === :maximize ? (Float64(low_d), Float64(mid_d), Float64(high_d)) :
         goal === :minimize ? (Float64(high_d), Float64(mid_d), Float64(low_d)) :
         (Float64(low_d), Float64(high_d), Float64(low_d))
    v <= xs[1] && return ds[1]
    v >= xs[3] && return ds[3]
    if v <= xs[2]
        return xs[2] > xs[1] ? ds[1] + (ds[2] - ds[1]) * (v - xs[1]) / (xs[2] - xs[1]) : ds[2]
    end
    return xs[3] > xs[2] ? ds[2] + (ds[3] - ds[2]) * (v - xs[2]) / (xs[3] - xs[2]) : ds[3]
end

"""
    overall_desirability(ds, importances = ones) -> Float64

The geometric mean of the response desirabilities weighted by their importances.
"""
function overall_desirability(ds::AbstractVector, importances::AbstractVector = ones(length(ds)))
    length(ds) == length(importances) || throw(ArgumentError("One importance per desirability."))
    keep = Int[i for i in eachindex(ds) if isfinite(ds[i]) && importances[i] > 0]
    isempty(keep) && return NaN
    w = sum(importances[keep])
    return exp(sum(importances[i] * log(max(ds[i], 1e-300)) for i in keep) / w)
end

"""
    response_limits(goal; lower, upper, middle = (lower + upper) / 2, importance = 1)

One response's limits for the desirability functions (the Response Limits property).
"""
response_limits(goal::Symbol; lower::Real, upper::Real, middle::Real = (lower + upper) / 2, importance::Real = 1) =
    (goal = goal, lower = Float64(lower), middle = Float64(middle), upper = Float64(upper),
     importance = Float64(importance))

function _profile_union(fits; dt::Union{Nothing,DataTable} = nothing)
    out = NamedTuple{(:name, :continuous, :low, :high, :mean, :levels),
                     Tuple{Symbol,Bool,Float64,Float64,Float64,Vector{String}}}[]
    for fit in fits, f in profile_factors(fit; dt = dt)
        any(g -> g.name == f.name, out) || push!(out, f)
    end
    return out
end

"""
    maximize_desirability(fits, limits; start = nothing, levels = 11, sweeps = 20,
                          dt = nothing, bounds = nothing, locked = Set{Symbol}(),
                          linear_constraints = (), trips = 1, max_iter = 250, tol = 1e-5)

Maximize overall desirability across `fits`. Supports optional natural-scale `dt`,
custom per-factor `bounds`, `locked` factors, `linear_constraints` (`(coeffs::Dict{Symbol,Float64}, rhs::Float64)`
representing `∑ a_i x_i <= rhs`), and multi-start `Optim.NelderMead()` refinement when `trips > 1`.
"""
function maximize_desirability(fits::AbstractVector{FitModelResult}, limits::AbstractVector;
                               start::Union{Nothing,AbstractDict} = nothing, levels::Integer = 11,
                               sweeps::Integer = 20, dt::Union{Nothing,DataTable} = nothing,
                               bounds::Union{Nothing,AbstractDict} = nothing,
                               locked::AbstractSet{Symbol} = Set{Symbol}(),
                               linear_constraints = (),
                               trips::Integer = 1, max_iter::Integer = 250, tol::Real = 1e-5)
    length(fits) == length(limits) || throw(ArgumentError("One response limit per fit."))
    factors = _profile_union(fits; dt = dt)
    lo_map = Dict{Symbol,Float64}()
    hi_map = Dict{Symbol,Float64}()
    for f in factors
        f.continuous || continue
        if bounds !== nothing && haskey(bounds, f.name)
            b = bounds[f.name]
            lo_map[f.name] = Float64(b[1]); hi_map[f.name] = Float64(b[2])
        else
            lo_map[f.name] = f.low; hi_map[f.name] = f.high
        end
    end
    function feasible(settings)
        for con in linear_constraints
            coeffs, rhs = con[1], Float64(con[2])
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            lhs <= rhs + 1e-9 || return false
        end
        return true
    end
    function constraint_penalty(settings)
        pen = 0.0
        for con in linear_constraints
            coeffs, rhs = con[1], Float64(con[2])
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            lhs > rhs && (pen += (lhs - rhs)^2)
        end
        return pen
    end
    function objective(settings)
        ds = Float64[]
        for (fit, lim) in zip(fits, limits)
            pred, _ = predict_at(fit, settings; dt = dt)
            push!(ds, desirability(pred, lim.goal; lower = lim.lower, middle = lim.middle, upper = lim.upper))
        end
        val = overall_desirability(ds, Float64[lim.importance for lim in limits])
        pen = constraint_penalty(settings)
        return pen > 0 ? (isfinite(val) ? val - 10.0 * (1.0 + pen) : -1e6) : val
    end
    base = Dict{Symbol,Any}()
    for f in factors
        v = (start !== nothing && haskey(start, f.name)) ? start[f.name] :
            (f.continuous ? f.mean : f.levels[1])
        base[f.name] = f.continuous ? clamp(Float64(v), lo_map[f.name], hi_map[f.name]) : v
    end
    free_cont = [f for f in factors if f.continuous && !(f.name in locked) && hi_map[f.name] > lo_map[f.name]]
    free_nom = [f for f in factors if !f.continuous && !(f.name in locked)]

    best_cur = copy(base)
    best = objective(best_cur)
    rng = Random.MersenneTwister(20261212)
    n_trips = max(1, Int(trips))

    for trip in 1:n_trips
        cur = copy(base)
        if trip > 1
            for f in free_cont
                cur[f.name] = lo_map[f.name] + rand(rng) * (hi_map[f.name] - lo_map[f.name])
            end
            for f in free_nom
                cur[f.name] = f.levels[rand(rng, 1:length(f.levels))]
            end
        end
        cur_val = objective(cur)
        # Coordinate sweeps (handles nominal & quick coarse continuous search)
        for _ in 1:sweeps
            improved = false
            for f in factors
                f.name in locked && continue
                pts = f.continuous ? collect(range(lo_map[f.name], hi_map[f.name]; length = Int(levels))) : Any[l for l in f.levels]
                for g in pts
                    trial = copy(cur)
                    trial[f.name] = g
                    val = objective(trial)
                    if isfinite(val) && (!isfinite(cur_val) || val > cur_val + 1e-12)
                        cur_val = val; cur = trial; improved = true
                    end
                end
            end
            improved || break
        end
        # Continuous refinement via Optim.NelderMead() when multi-start or constraints active
        if !isempty(free_cont) && (n_trips > 1 || !isempty(linear_constraints))
            x0 = Float64[(cur[f.name] - lo_map[f.name]) / (hi_map[f.name] - lo_map[f.name]) for f in free_cont]
            function neg_obj(u)
                trial = copy(cur)
                box_pen = 0.0
                for (k, f) in enumerate(free_cont)
                    uk = clamp(u[k], 0.0, 1.0)
                    box_pen += (u[k] - uk)^2
                    trial[f.name] = lo_map[f.name] + uk * (hi_map[f.name] - lo_map[f.name])
                end
                v = objective(trial)
                return -(isfinite(v) ? v : -1e6) + 100.0 * box_pen
            end
            res_opt = Optim.optimize(neg_obj, x0, Optim.NelderMead(),
                                     Optim.Options(iterations = Int(max_iter), f_abstol = Float64(tol)))
            u_best = Optim.minimizer(res_opt)
            trial = copy(cur)
            for (k, f) in enumerate(free_cont)
                uk = clamp(u_best[k], 0.0, 1.0)
                trial[f.name] = lo_map[f.name] + uk * (hi_map[f.name] - lo_map[f.name])
            end
            v_opt = objective(trial)
            if isfinite(v_opt) && (!isfinite(cur_val) || v_opt > cur_val)
                cur = trial; cur_val = v_opt
            end
        end
        if isfinite(cur_val) && (!isfinite(best) || cur_val > best)
            best = cur_val; best_cur = cur
        end
    end

    preds = Float64[predict_at(fit, best_cur; dt = dt)[1] for fit in fits]
    ds = Float64[desirability(preds[i], limits[i].goal; lower = limits[i].lower, middle = limits[i].middle,
                              upper = limits[i].upper) for i in eachindex(fits)]
    overall = overall_desirability(ds, Float64[lim.importance for lim in limits])
    return (settings = best_cur, predicted = preds, desirabilities = ds, overall = overall,
            feasible = feasible(best_cur))
end

profile_factors(fits::AbstractVector{<:FitModelResult}; dt::Union{Nothing,DataTable} = nothing) =
    _profile_union(fits; dt = dt)
