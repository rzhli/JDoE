# Standalone OC Curves dialog backend (Analyze > Quality and Process > OC Curves).
# Does not require an open data table; computes exact operating characteristic
# curves through JDoEStats.oc_curve and emits a standard AnalysisReport + PlotSpec.

const _OC_CHART_LABELS = Dict{Symbol,String}(
    :xbar => "XBar",
    :p => "P",
    :np => "NP",
    :c => "C",
    :u => "U",
)

function _oc_number(request::AbstractDict, key::String; default = nothing)
    raw = get(request, key, default)
    raw === nothing && throw(ArgumentError("'$key' is required."))
    if raw isa AbstractString
        val = tryparse(Float64, strip(raw))
        val === nothing && throw(ArgumentError("'$key' must be a finite number."))
        raw = val
    end
    raw isa Real && !(raw isa Bool) && isfinite(raw) ||
        throw(ArgumentError("'$key' must be a finite number."))
    return Float64(raw)
end

function _op_oc_curve(request::DesktopObject, ::String)
    kind_str = lowercase(strip(_desktop_string(request, "kind"; default = "xbar")))
    kind = Symbol(kind_str)
    haskey(_OC_CHART_LABELS, kind) ||
        throw(ArgumentError("OC Curve kind must be xbar, p, np, c or u; got '$kind_str'."))
    lcl = _oc_number(request, "lcl")
    ucl = _oc_number(request, "ucl")
    lcl <= ucl || throw(ArgumentError("LCL ($lcl) must not exceed UCL ($ucl)."))
    n = kind === :c ? 1.0 : _oc_number(request, "n"; default = kind === :xbar ? 5.0 : 50.0)
    n >= 1 && isinteger(n) || throw(ArgumentError("Sample size n must be a positive integer."))
    sigma = kind === :xbar ? _oc_number(request, "sigma"; default = 1.0) : 1.0
    sigma > 0 || throw(ArgumentError("Sigma must be positive."))
    center = kind === :xbar ? _oc_number(request, "center"; default = (lcl + ucl) / 2) : 0.0
    if kind === :p
        (0.0 <= lcl && ucl <= 1.0) || throw(ArgumentError("P-chart LCL and UCL must lie in [0, 1]."))
    elseif kind in (:np, :c, :u)
        lcl >= 0.0 || throw(ArgumentError("$(_OC_CHART_LABELS[kind])-chart LCL must be non-negative."))
    end
    oc = JDoEStats.oc_curve(kind; lcl = lcl, ucl = ucl, n = n, sigma = sigma, center = center)
    param_rows = Vector{Any}[
        Any["Chart Type", _OC_CHART_LABELS[kind]],
        Any["LCL", lcl],
        Any["UCL", ucl],
    ]
    kind === :c || push!(param_rows, Any["Sample Size (n)", Int(n)])
    if kind === :xbar
        push!(param_rows, Any["Sigma", sigma])
        push!(param_rows, Any["Center", center])
    end
    probe_raw = get(request, "probe", nothing)
    probe_val = nothing
    if probe_raw !== nothing && !(probe_raw isa AbstractString && isempty(strip(probe_raw)))
        pv = _oc_number(request, "probe")
        if kind === :p && !(0.0 <= pv <= 1.0)
            throw(ArgumentError("Evaluated proportion must lie in [0, 1]."))
        elseif kind in (:np, :c, :u) && pv < 0.0
            throw(ArgumentError("Evaluated value must be non-negative."))
        end
        probe_val = pv
        ev = JDoEStats.oc_curve(kind; lcl = lcl, ucl = ucl, n = n, sigma = sigma, center = center,
                                points = 2, xrange = (pv, pv))
        push!(param_rows, Any["Evaluated $(oc.xlabel)", pv])
        push!(param_rows, Any["Beta (Type II Error)", ev.beta[1]])
        push!(param_rows, Any["Probability of Detection (1 - Beta)", ev.detection[1]])
    end
    # Sample 11 evenly spaced points from the 201-point curve for the numeric table.
    sample_idx = round.(Int, range(1, length(oc.x); length = min(11, length(oc.x))))
    curve_rows = Vector{Any}[Any[oc.x[i], oc.beta[i], oc.detection[i]] for i in sample_idx]
    title = "OC Curve: " * _OC_CHART_LABELS[kind]
    plot = PlotNode(PlotSpec(:oc_curve;
        data = Dict("x" => oc.x, "detection" => oc.detection, "beta" => oc.beta),
        options = Dict("kind" => String(kind), "xlabel" => oc.xlabel,
                       "ylabel" => "Probability of Detection")))
    kids = ReportNode[
        plot,
        OutlineNode("Parameters", TableNode(["Parameter", "Value"], param_rows)),
        OutlineNode("Operating Characteristic Table",
            TableNode([oc.xlabel, "Beta (Type II Error)", "Probability of Detection"], curve_rows)),
    ]
    script_args = String["Kind( \"$(_OC_CHART_LABELS[kind])\" )", "LCL( $lcl )", "UCL( $ucl )"]
    kind === :c || push!(script_args, "Sample Size( $(Int(n)) )")
    if kind === :xbar
        push!(script_args, "Sigma( $sigma )")
        push!(script_args, "Center( $center )")
    end
    stmt = "OC Curve( " * join(script_args, ", ") * " );"
    report = AnalysisReport(:OCCurve,
        Dict(:kind => kind, :lcl => lcl, :ucl => ucl, :n => Int(n), :sigma => sigma, :center => center,
             :probe => probe_val),
        OutlineNode(title, kids); script = [stmt])
    _record_report!(SESSION[], report)
    return "Computed $(title)."
end
