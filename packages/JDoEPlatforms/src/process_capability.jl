# ---------------------------------------------------------------------------
# Process Capability platform (Analyze > Quality and Process > Process Capability)
#
# Observed in the reference: `Process Capability( Process Variables( :y1, :y2 ),
# ... )`; reads each column's `SpecLimits` property by default, with optional
# launcher fallback/override limits (`lsl`, `target`, `usl`) and optional fixed
# `sigma`. Reuses `JDoEStats.process_capability` and `_capability_tables`.
# ---------------------------------------------------------------------------

function _pc_resolve_limits(col::Column, opts::Dict{Symbol,Any})
    prop = get_property(col, SpecLimits)
    lsl = haskey(opts, :lsl) && opts[:lsl] !== nothing ? Float64(opts[:lsl]) :
          (prop === nothing ? nothing : prop.lsl)
    usl = haskey(opts, :usl) && opts[:usl] !== nothing ? Float64(opts[:usl]) :
          (prop === nothing ? nothing : prop.usl)
    target = haskey(opts, :target) && opts[:target] !== nothing ? Float64(opts[:target]) :
             (prop === nothing ? nothing : prop.target)
    (lsl !== nothing || usl !== nothing) ||
        throw(ArgumentError("Column '$(col.name)' has no Spec Limits property. Set Spec Limits in Column Info or enter LSL/USL in the dialog."))
    return lsl, target, usl
end

function _pc_group_nodes(sub::DataTable, ys::Vector{Symbol}, freq::Union{Nothing,Symbol},
                         opts::Dict{Symbol,Any}, level::Float64)
    sigma_opt = get(opts, :sigma, nothing)
    sigma = sigma_opt === nothing ? nothing : Float64(sigma_opt)
    summary_rows = Vector{Any}[]
    detail_nodes = ReportNode[]
    for y in ys
        col = column(sub, y)
        lsl, target, usl = _pc_resolve_limits(col, opts)
        raw = _col_values(sub, y, freq)
        vals = Float64[Float64(v) for v in raw if v isa Real && isfinite(v)]
        pc = JDoEStats.process_capability(vals; lsl = lsl, usl = usl, target = target,
                                          sigma = sigma, level = level)
        push!(summary_rows, Any[
            String(y), _val(pc.lsl), _val(pc.target), _val(pc.usl),
            pc.n, _val(pc.mean), _val(pc.std),
            _val(pc.cp), _val(pc.cpk), _val(pc.cpm), _val(pc.actual_pct_total),
        ])
        plot_opts = Dict{String,Any}("column" => String(y))
        lsl === nothing || (plot_opts["lsl"] = lsl)
        target === nothing || (plot_opts["target"] = target)
        usl === nothing || (plot_opts["usl"] = usl)
        plot = PlotNode(PlotSpec(:capability_histogram;
            data = Dict("values" => vals), options = plot_opts))
        kids = ReportNode[plot]
        append!(kids, _capability_tables(pc))
        push!(detail_nodes, OutlineNode("Individual Detail: $(y)", kids))
    end
    summary = OutlineNode("Overall Sigma Capability Summary Report",
        TableNode(["Process", "LSL", "Target", "USL", "N", "Mean", "Std Dev", "Cp", "Cpk", "Cpm", "Actual % Outside"],
                  summary_rows))
    return ReportNode[summary, detail_nodes...]
end

function _run(::Val{:ProcessCapability}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    isempty(roles.y) && throw(ArgumentError("Process Capability needs at least one continuous Y column."))
    length(roles.freq) <= 1 || throw(ArgumentError("Process Capability takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    for y in roles.y
        _is_continuous(dt, y) ||
            throw(ArgumentError("Process Capability requires continuous numeric columns; '$y' is not continuous."))
    end
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        nodes = _pc_group_nodes(sub, roles.y, freq, opts, lvl)
        if isempty(suffix)
            append!(children, nodes)
        else
            push!(children, OutlineNode("Process Capability " * suffix, nodes))
        end
    end
    parts = String["Process Variables( " * join((":" * String(y) for y in roles.y), ", ") * " )"]
    spec_parts = String[]
    get(opts, :lsl, nothing) !== nothing && push!(spec_parts, "LSL( $(_cc_num(opts[:lsl])) )")
    get(opts, :target, nothing) !== nothing && push!(spec_parts, "Target( $(_cc_num(opts[:target])) )")
    get(opts, :usl, nothing) !== nothing && push!(spec_parts, "USL( $(_cc_num(opts[:usl])) )")
    isempty(spec_parts) || push!(parts, "Spec Limits( " * join(spec_parts, ", ") * " )")
    get(opts, :sigma, nothing) !== nothing && push!(parts, "Sigma( $(_cc_num(opts[:sigma])) )")
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    lvl == 0.95 || push!(parts, "Set Alpha Level( $(_cc_num(1 - lvl)) )")
    statements = [string("Process Capability( ", join(parts, ", "), " );")]
    return AnalysisReport(:ProcessCapability,
                          Dict(:Y => roles.y, :By => roles.by, :Freq => roles.freq, :level => lvl, :options => opts),
                          OutlineNode("Process Capability", children);
                          script = statements)
end
