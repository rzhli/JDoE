# ---------------------------------------------------------------------------
# Profiler and Contour Profiler platforms (P3 §8) on Fit Model (Standard
# Least Squares) fits.
#
# Observed: `Run( Profiler( 1 ) )` in the Fit Model scripts; `Profiler( 1,
# Confidence Intervals( 1 ), Term Value( DegreesC( 225, Lock( 0 ), Show( 1 ) ),
# HoursL( 1200, Lock( 0 ), Show( 1 ) ) ) )` in the sample tables; string
# table: "Prediction Profiler — the change in predicted response as you vary
# one factor at a time, holding the other factors at their current values",
# Confidence Intervals, Desirability Functions, Maximize Desirability,
# Maximization Options, Set / Save Desirabilities, Response Limits (Goal,
# Lower, Middle, Upper, Importance), Default N Levels, Maximize and Remember,
# Remembered Settings; Contour Profiler (Factor, Current X, Contour, Current
# Y, Lo Limit, Hi Limit, Horizontal Factor, Vertical Factor, Grid Density,
# "Cannot contour, need two or more continuous factors"). Inferred: the
# tables that stand in for the graphs, the nominal `Term Value` form and the
# `Contour Profiler( 1, Horizontal Factor( ), Vertical Factor( ), Term Value( ) )`
# statement.
# ---------------------------------------------------------------------------

const _GOAL_NAMES = Dict(:maximize => "Maximize", :minimize => "Minimize", :match_target => "Match Target",
                         :none => "None")

function _profiler_fits(sub::DataTable, ys::Vector{Symbol}, effects::Vector{String}, level::Float64)
    return [JDoEStats.fit_model(sub, y, effects; level = level) for y in ys]
end

function _profiler_current(factors, opts::Dict{Symbol,Any})
    given = get(opts, :settings, Dict{Symbol,Any}())
    cur = Dict{Symbol,Any}()
    for f in factors
        v = get(given, f.name, get(given, String(f.name),
                get(given, JDoEData.normalize_name(String(f.name)), nothing)))
        cur[f.name] = v !== nothing ? v : (f.continuous ? f.mean : f.levels[1])
    end
    return cur
end

# Response limits from options[:response_limits] (NamedTuple or Dict per response) or the DOE
# responses metadata of the table; `nothing` when a response has none.
function _profiler_limits(sub::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any})
    rl = get(opts, :response_limits, Dict{Symbol,Any}())
    meta = get(sub.metadata, "doe", nothing)
    out = Any[]
    for y in ys
        spec = get(rl, y, get(rl, String(y), nothing))
        if spec === nothing && meta !== nothing
            for r in get(meta, "responses", Any[])
                r["name"] == String(y) || continue
                lo = r["lower"]; hi = r["upper"]
                (lo isa Real && hi isa Real && isfinite(lo) && isfinite(hi) && lo < hi) || continue
                imp = r["importance"]
                spec = Dict(:goal => Symbol(r["goal"]), :lower => Float64(lo), :upper => Float64(hi),
                            :importance => (imp isa Real && isfinite(imp)) ? Float64(imp) : 1.0)
            end
        end
        if spec === nothing
            push!(out, nothing)
        else
            lo = spec[:lower]; hi = spec[:upper]
            push!(out, JDoEStats.response_limits(Symbol(spec[:goal]); lower = lo, upper = hi,
                                                 middle = get(spec, :middle, (lo + hi) / 2),
                                                 importance = get(spec, :importance, 1.0)))
        end
    end
    return out
end

_profiler_value(v) = v isa Real ? _cc_num(v) : "\"$v\""

function _term_value_script(factors, current)
    return "Term Value( " *
           join(["$(f.name)( $(_profiler_value(current[f.name])), Lock( 0 ), Show( 1 ) )" for f in factors], ", ") * " )"
end

function _profiler_kids(sub::DataTable, ys::Vector{Symbol}, effects::Vector{String}, opts::Dict{Symbol,Any},
                        level::Float64, capture::Ref{Any})
    fits = _profiler_fits(sub, ys, effects, level)
    factors = JDoEStats.profile_factors(fits)
    current = _profiler_current(factors, opts)
    capture[] = (factors = factors, current = current)
    nlev = Int(get(opts, :n_levels, 41))
    ci = get(opts, :confidence_intervals, false)
    pct = _mv_pct(level)
    kids = ReportNode[OutlineNode("Current X", TableNode(["Factor", "Current X"],
                                                         Any[Any[String(f.name), current[f.name]] for f in factors]))]
    preds = Float64[]
    for (fit, y) in zip(fits, ys)
        tq = Distributions.quantile(Distributions.TDist(max(fit.df_error, 1)), 1 - (1 - level) / 2)
        p0, s0 = JDoEStats.predict_at(fit, current)
        push!(preds, p0)
        rows = Vector{Any}[Any["Current Y", _val(p0)]]
        ci && push!(rows, Any["Lower $pct%", _val(p0 - tq * s0)], Any["Upper $pct%", _val(p0 + tq * s0)])
        ykids = ReportNode[TableNode(["", "Value"], rows)]
        profiles = ReportNode[]
        plotdata = Dict{String,Any}()
        for f in factors
            grid = f.continuous ? collect(range(f.low, f.high; length = nlev)) : Any[l for l in f.levels]
            trows = Vector{Any}[]
            pv = Float64[]; lo = Float64[]; hi = Float64[]
            for gv in grid
                s = copy(current); s[f.name] = gv
                p, se = JDoEStats.predict_at(fit, s)
                push!(pv, p); push!(lo, p - tq * se); push!(hi, p + tq * se)
                row = Any[gv, _val(p)]
                ci && append!(row, Any[_val(p - tq * se), _val(p + tq * se)])
                push!(trows, row)
            end
            cols = ci ? [String(f.name), "Pred $y", "Lower $pct%", "Upper $pct%"] : [String(f.name), "Pred $y"]
            push!(profiles, OutlineNode(String(f.name), TableNode(cols, trows)))
            plotdata[String(f.name)] = Dict("grid" => grid, "predicted" => pv, "lower" => lo, "upper" => hi)
        end
        push!(ykids, PlotNode(PlotSpec(:prediction_profiler; data = plotdata,
                                       options = Dict("response" => String(y), "current" => copy(current),
                                                      "confidence_intervals" => ci))))
        push!(ykids, OutlineNode("Profiles", profiles))
        push!(kids, OutlineNode(String(y), ykids))
    end
    limits = _profiler_limits(sub, ys, opts)
    if get(opts, :desirability_functions, false)
        all(l -> l !== nothing, limits) ||
            throw(ArgumentError("Desirability functions need response limits for every response (options[:response_limits] or the table's DOE responses)."))
        ds = Float64[JDoEStats.desirability(preds[i], limits[i].goal; lower = limits[i].lower,
                                            middle = limits[i].middle, upper = limits[i].upper) for i in eachindex(ys)]
        imps = Float64[l.importance for l in limits]
        drows = Vector{Any}[Any[String(ys[i]), _GOAL_NAMES[limits[i].goal], limits[i].lower, limits[i].middle,
                                limits[i].upper, limits[i].importance, _val(preds[i]), _val(ds[i])]
                            for i in eachindex(ys)]
        push!(drows, Any["Overall", missing, missing, missing, missing, missing, missing,
                         _val(JDoEStats.overall_desirability(ds, imps))])
        push!(kids, OutlineNode("Desirability Functions",
            TableNode(["Response", "Goal", "Lower", "Middle", "Upper", "Importance", "Current Y", "Desirability"], drows)))
        if get(opts, :maximize_desirability, false)
            m = JDoEStats.maximize_desirability(fits, limits; start = current,
                                                levels = Int(get(opts, :maximize_levels, 11)))
            srows = Vector{Any}[Any[String(f.name), m.settings[f.name]] for f in factors]
            rrows = Vector{Any}[Any[String(ys[i]), _val(m.predicted[i]), _val(m.desirabilities[i])] for i in eachindex(ys)]
            push!(rrows, Any["Overall", missing, _val(m.overall)])
            push!(kids, OutlineNode("Maximize Desirability", ReportNode[
                TableNode(["Factor", "Setting"], srows), TableNode(["Response", "Predicted", "Desirability"], rrows)]))
        end
    end
    return kids
end

function _profiler_statement(ys::Vector{Symbol}, effects::Vector{String}, run_part::String, roles::RoleSpec)
    parsed = JDoEStats.Effect[JDoEStats.parse_effect(e) for e in effects]
    parts = String[_role_call(:Y, ys), "Effects( " * join(_effect_script.(parsed), ", ") * " )",
                   "Personality( \"Standard Least Squares\" )"]
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    push!(parts, "Run( " * run_part * " )")
    return "Fit Model( " * join(parts, ", ") * " );"
end

function _profiler_effects(roles::RoleSpec, opts::Dict{Symbol,Any}, name::String)
    effects = haskey(opts, :effects) ? String[string(e) for e in opts[:effects]] : String[String(x) for x in roles.x]
    isempty(effects) && throw(ArgumentError("$name needs X effects (roles or options[:effects])."))
    return effects
end

"""
    _run(::Val{:Profiler}, dt, roles; level, options) -> AnalysisReport

Prediction Profiler of Standard Least Squares fits of every Y on the effects (X roles or
`options[:effects]`): Current X, per response the Current Y (with `confidence_intervals`), the
profile traces over `n_levels` settings per factor, and on request the Desirability Functions and
Maximize Desirability (`response_limits`, `settings`, `maximize_levels`).
"""
function _run(::Val{:Profiler}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Profiler needs at least one Y column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    effects = _profiler_effects(roles, opts, "Profiler")
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Prediction Profiler", dt, roles, sub -> _profiler_kids(sub, roles.y, effects, opts, lvl, capture))
    runparts = String["1"]
    get(opts, :confidence_intervals, false) && push!(runparts, "Confidence Intervals( 1 )")
    capture[] === nothing || push!(runparts, _term_value_script(capture[].factors, capture[].current))
    get(opts, :desirability_functions, false) && push!(runparts, "Desirability Functions( 1 )")
    get(opts, :maximize_desirability, false) && push!(runparts, "Maximize Desirability")
    statement = _profiler_statement(roles.y, effects, "Profiler( " * join(runparts, ", ") * " )", roles)
    return AnalysisReport(:Profiler, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :effects => effects), root;
                          script = [statement])
end

function _contour_kids(sub::DataTable, ys::Vector{Symbol}, effects::Vector{String}, opts::Dict{Symbol,Any},
                       level::Float64, capture::Ref{Any})
    fits = _profiler_fits(sub, ys, effects, level)
    factors = JDoEStats.profile_factors(fits)
    cont = [f for f in factors if f.continuous]
    length(cont) >= 2 || throw(ArgumentError("Cannot contour, need two or more continuous factors."))
    h = Symbol(get(opts, :horizontal, cont[1].name))
    v = Symbol(get(opts, :vertical, cont[2].name))
    h != v || throw(ArgumentError("The horizontal and vertical factors must differ."))
    fh = cont[findfirst(f -> f.name == h, cont)]
    fv = cont[findfirst(f -> f.name == v, cont)]
    current = _profiler_current(factors, opts)
    capture[] = (factors = factors, current = current, horizontal = h, vertical = v)
    n = Int(get(opts, :grid, 21))
    hgrid = collect(range(fh.low, fh.high; length = n))
    vgrid = collect(range(fv.low, fv.high; length = n))
    limits = _profiler_limits(sub, ys, opts)
    contours = get(opts, :contour, Dict{Symbol,Any}())
    frows = Vector{Any}[Any[String(f.name), current[f.name], f.name == h ? "Horizontal" : f.name == v ? "Vertical" : ""]
                        for f in factors]
    rrows = Vector{Any}[]
    surfaces = Dict{String,Any}()
    for (fit, y, lim) in zip(fits, ys, limits)
        p0, _ = JDoEStats.predict_at(fit, current)
        c = get(contours, y, get(contours, String(y), p0))
        push!(rrows, Any[String(y), _val(c), _val(p0), lim === nothing ? missing : lim.lower,
                         lim === nothing ? missing : lim.upper])
        Z = zeros(n, n)
        for (i, hv) in enumerate(hgrid), (j, vv) in enumerate(vgrid)
            s = copy(current); s[h] = hv; s[v] = vv
            Z[i, j] = JDoEStats.predict_at(fit, s)[1]
        end
        surfaces[String(y)] = Z
    end
    return ReportNode[TableNode(["Factor", "Current X", "Role"], frows),
                      TableNode(["Response", "Contour", "Current Y", "Lo Limit", "Hi Limit"], rrows),
                      PlotNode(PlotSpec(:contour_profiler;
                                        data = Dict("horizontal" => String(h), "vertical" => String(v),
                                                    "hgrid" => hgrid, "vgrid" => vgrid, "surfaces" => surfaces),
                                        options = Dict("contours" => Dict(String(r[1]) => r[2] for r in rrows),
                                                       "lo_limit" => Dict(String(r[1]) => r[4] for r in rrows),
                                                       "hi_limit" => Dict(String(r[1]) => r[5] for r in rrows))))]
end

"""
    _run(::Val{:ContourProfiler}, dt, roles; level, options) -> AnalysisReport

Contour Profiler of Standard Least Squares fits: prediction surfaces over a `grid` of the
`horizontal` and `vertical` continuous factors with the other factors at their current
`settings`, the Factor / Current X table and the Response / Contour / Current Y / Lo Limit / Hi
Limit table (limits from `response_limits`).
"""
function _run(::Val{:ContourProfiler}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Contour Profiler needs at least one Y column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    effects = _profiler_effects(roles, opts, "Contour Profiler")
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Contour Profiler", dt, roles, sub -> _contour_kids(sub, roles.y, effects, opts, lvl, capture))
    runparts = String["1"]
    if capture[] !== nothing
        push!(runparts, "Horizontal Factor( :$(capture[].horizontal) )", "Vertical Factor( :$(capture[].vertical) )")
        push!(runparts, _term_value_script(capture[].factors, capture[].current))
    end
    statement = _profiler_statement(roles.y, effects, "Contour Profiler( " * join(runparts, ", ") * " )", roles)
    return AnalysisReport(:ContourProfiler, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :effects => effects),
                          root; script = [statement])
end
