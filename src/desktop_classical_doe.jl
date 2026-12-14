# Desktop backend for the 4 Classical / Special Purpose DOE dialogs:
# Screening Design, Response Surface Design, Mixture Design, Space Filling Design.
# Uses JDoEStats builders directly; keeps an independent preview table until Make Table.

const _CLASSICAL_DOE_PREVIEW = Ref{Union{Nothing,DataTable}}(nothing)

function _classical_doe_factors(raw, kind::String)
    raw isa AbstractVector && !isempty(raw) ||
        throw(ArgumentError("Define at least one factor."))
    factors = DOEFactor[]
    seen = Set{String}()
    for item in raw
        item isa AbstractDict || throw(ArgumentError("Each factor must be an object."))
        name = strip(_desktop_string(item, "name"))
        name in seen && throw(ArgumentError("Duplicate factor name '$name'."))
        push!(seen, name)
        fkind = lowercase(strip(_desktop_string(item, "kind"; default = "continuous")))
        if fkind == "categorical" && kind in ("screening", "full_factorial")
            lv = get(item, "levels", String["L1", "L2"])
            lv isa AbstractVector && length(lv) >= 2 ||
                throw(ArgumentError("Categorical factor '$name' must have at least 2 levels."))
            kind == "screening" && length(lv) != 2 &&
                throw(ArgumentError("Screening categorical factor '$name' must have exactly 2 levels."))
            push!(factors, categorical_factor(name, String.(lv)))
        elseif kind == "full_factorial" && haskey(item, "levels") && item["levels"] isa AbstractVector && length(item["levels"]) >= 2
            vals = Float64[]
            for x in item["levels"]
                v = x isa Real ? Float64(x) : tryparse(Float64, strip(string(x)))
                v === nothing && throw(ArgumentError("Continuous factor '$name' level '$x' must be numeric."))
                push!(vals, v)
            end
            length(unique(vals)) >= 2 || throw(ArgumentError("Continuous factor '$name' needs at least 2 distinct levels."))
            push!(factors, continuous_factor(name, vals))
        else
            lo = _doe_number(item, "low"; default = kind == "mixture" ? 0.0 : -1.0)
            hi = _doe_number(item, "high"; default = 1.0)
            lo < hi || throw(ArgumentError("Factor '$name' requires low < high."))
            push!(factors, continuous_factor(name, lo, hi))
        end
    end
    return factors
end

function _opt_resp_num(item, key::String)
    v = get(item, key, nothing)
    v === nothing && return NaN
    v isa Real && return Float64(v)
    s = strip(string(v))
    (isempty(s) || s == ".") && return NaN
    p = tryparse(Float64, s)
    return p === nothing ? NaN : p
end

function _classical_doe_responses(raw)
    responses = DOEResponse[]
    raw === nothing && return responses
    raw isa AbstractVector || throw(ArgumentError("'responses' must be an array."))
    for item in raw
        item isa AbstractDict || continue
        name = strip(_desktop_string(item, "name"; default = "Y"))
        isempty(name) && continue
        gs = replace(lowercase(strip(_desktop_string(item, "goal"; default = "maximize"))), " " => "_")
        goal = Symbol(gs)
        goal in (:maximize, :minimize, :match_target, :none) || (goal = :maximize)
        lo = _opt_resp_num(item, "lower")
        hi = _opt_resp_num(item, "upper")
        imp = _opt_resp_num(item, "importance")
        push!(responses, DOEResponse(name = name, goal = goal, lower = lo, upper = hi, importance = imp))
    end
    return responses
end

function _classical_doe_preview_payload(dt::DataTable, notes::String)
    pv = table_preview(dt; maxrows = 500, offset = 0)
    return Dict{String,Any}(
        "name" => dt.name,
        "rows" => n_rows(dt),
        "cols" => n_cols(dt),
        "columns" => pv.columns,
        "preview_rows" => pv.rows,
        "notes" => notes,
    )
end

function _desktop_full_factorial_build(request::AbstractDict, factors::Vector{DOEFactor},
                                       responses::Vector{DOEResponse}, run_order::Symbol, seed)
    cp = _desktop_integer(request, "center_points"; default = 0, min = 0, max = 50)
    reps = _desktop_integer(request, "replicates"; default = 0, min = 0, max = 20)
    inc_ord = _desktop_boolean(request, "include_order"; default = false)
    res = full_factorial_design(factors; responses = responses, center_points = cp,
                                replicates = reps, run_order = run_order, seed = seed,
                                name = "Full Factorial")
    out_dt = res.table
    # Attach Coding, DesignRole, Units & ResponseLimits column properties
    raw_f = get(request, "factors", Any[])
    for (i, f) in enumerate(factors)
        if f.kind === :continuous
            set_property!(out_dt, f.name, Coding(f.low, f.high))
            set_property!(out_dt, f.name, DesignRole("Continuous"))
        else
            set_property!(out_dt, f.name, DesignRole("Categorical"))
        end
        if raw_f isa AbstractVector && i <= length(raw_f) && raw_f[i] isa AbstractDict
            u = strip(string(get(raw_f[i], "units", "")))
            isempty(u) || set_property!(out_dt, f.name, Units(u))
        end
    end
    raw_r = get(request, "responses", Any[])
    for (i, r) in enumerate(responses)
        gstr = r.goal === :minimize ? "Minimize" : r.goal === :match_target ? "Match Target" :
               r.goal === :none ? "None" : "Maximize"
        lo = isnan(r.lower) ? nothing : r.lower
        hi = isnan(r.upper) ? nothing : r.upper
        mid = (lo !== nothing && hi !== nothing) ? (lo + hi) / 2 : nothing
        imp = isnan(r.importance) ? nothing : r.importance
        set_property!(out_dt, r.name, ResponseLimits(; goal = gstr, lower = lo, middle = mid, upper = hi, importance = imp))
        if raw_r isa AbstractVector && i <= length(raw_r) && raw_r[i] isa AbstractDict
            u = strip(string(get(raw_r[i], "units", "")))
            isempty(u) || set_property!(out_dt, r.name, Units(u))
        end
    end
    if inc_ord && !has_column(out_dt, "Run Order")
        pos = (!isempty(out_dt.columns) && out_dt.columns[1].name == "Pattern") ? 2 : 1
        insert!(out_dt.columns, pos, Column("Run Order", collect(1:n_rows(out_dt));
                                            data_type = :Numeric, modeling_type = :Continuous))
    end
    dims = join([string(f.kind === :continuous ? max(2, length(f.levels)) : length(f.levels)) for f in factors], "×")
    notes = "Full Factorial ($dims, $(n_rows(out_dt)) runs$(reps > 0 ? ", $reps replicate(s)" : "")$(cp > 0 ? ", $cp center point(s)" : ""))"
    return out_dt, notes
end

function _desktop_classical_doe_build(request::AbstractDict)
    kind = lowercase(strip(_desktop_string(request, "kind")))
    factors = kind in ("bibd", "maxdiff", "msa") ? DOEFactor[] : _classical_doe_factors(get(request, "factors", Any[]), kind)
    responses = _classical_doe_responses(get(request, "responses", Any[]))
    run_order = Symbol(lowercase(strip(_desktop_string(request, "run_order"; default = "randomize"))))
    run_order in (:randomize, :sort_left_to_right, :sort_right_to_left, :keep_the_same) ||
        (run_order = :randomize)
    seed_raw = get(request, "seed", nothing)
    seed = (seed_raw === nothing || (seed_raw isa AbstractString && isempty(strip(seed_raw)))) ? nothing :
           (seed_raw isa AbstractString ? parse(Int, strip(seed_raw)) : Int(seed_raw))
    dt, notes = if kind == "full_factorial"
        _desktop_full_factorial_build(request, factors, responses, run_order, seed)
    else
        _desktop_classical_doe_build_other(request, kind, factors, responses, run_order, seed)
    end
    # Persist dialog spec in table metadata so clicking "DOE Dialog" restores
    # the Classical / Full Factorial dialog immediately without running JDoEScript.
    dt.metadata["classical_doe_spec"] = Dict{String,Any}(
        "kind" => kind,
        "factors" => deepcopy(get(request, "factors", Any[])),
        "responses" => deepcopy(get(request, "responses", Any[])),
        "run_order" => String(run_order),
        "seed" => seed === nothing ? "" : string(seed),
        "replicates" => _desktop_integer(request, "replicates"; default = 0, min = 0, max = 20),
        "center_points" => _desktop_integer(request, "center_points"; default = 0, min = 0, max = 50),
        "include_order" => _desktop_boolean(request, "include_order"; default = false),
    )
    return dt, notes
end

function _desktop_classical_doe_build_other(request::AbstractDict, kind::String, factors::Vector{DOEFactor},
                                            responses::Vector{DOEResponse}, run_order::Symbol, seed)
    if kind == "screening"
            choice = _desktop_integer(request, "choice"; default = 1, min = 1, max = 64)
            res = screening_design(factors; choice = choice, responses = responses,
                                   run_order = run_order, seed = seed)
            ch = screening_designs(length(factors))[choice]
            res.table, "Screening: $(ch.runs) runs ($(ch.type), resolution $(ch.resolution))"
        elseif kind == "rsm"
            rtype = Symbol(lowercase(strip(_desktop_string(request, "rsm_type"; default = "ccd"))))
            axial = Symbol(lowercase(strip(_desktop_string(request, "axial"; default = "rotatable"))))
            inscribe = _desktop_boolean(request, "inscribe"; default = false)
            cp = _desktop_integer(request, "center_points"; default = 3, min = 0, max = 50)
            res = response_surface_design(factors; type = rtype, axial = axial, inscribe = inscribe,
                                          center_points = cp, responses = responses,
                                          run_order = run_order, seed = seed)
            res.table, "Response Surface ($(uppercase(String(rtype))), $(n_rows(res.table)) runs)"
        elseif kind == "mixture"
            mtype = Symbol(lowercase(strip(_desktop_string(request, "mixture_type"; default = "simplex_centroid"))))
            deg = _desktop_integer(request, "degree"; default = length(factors), min = 1, max = 10)
            lv = _desktop_integer(request, "levels"; default = 3, min = 2, max = 20)
            res = mixture_design(factors; type = mtype, degree = deg, levels = lv,
                                 responses = responses, run_order = run_order, seed = seed)
            res.table, "Mixture ($(mtype), $(n_rows(res.table)) runs)"
        elseif kind == "space_filling"
            stype = Symbol(lowercase(strip(_desktop_string(request, "sf_type"; default = "latin_hypercube"))))
            runs = _desktop_integer(request, "runs"; default = max(10, 5 * length(factors)), min = 2, max = 2000)
            res = space_filling_design(factors; type = stype, runs = runs,
                                       responses = responses, seed = seed, run_order = run_order)
            res.table, "Space Filling ($(stype), $(n_rows(res.table)) runs)"
        elseif kind == "taguchi"
            arr = uppercase(strip(_desktop_string(request, "array"; default = "L8")))
            res = taguchi_design(arr, factors; responses = responses)
            res.table, "Taguchi Array $(res.array) ($(res.runs) runs, $(res.levels) levels)"
        elseif kind == "bibd"
            tr = _desktop_integer(request, "treatments"; default = 4, min = 3, max = 20)
            bk = _desktop_integer(request, "block_size"; default = 2, min = 2, max = tr - 1)
            rname = isempty(responses) ? "Y" : responses[1].name
            res = bibd_design(; treatments = tr, block_size = bk, response = rname, seed = seed)
            res.table, "BIBD (t=$(res.treatments), k=$(res.block_size), b=$(res.blocks), r=$(res.replications), λ=$(res.lambda))"
        elseif kind == "choice"
            ns = _desktop_integer(request, "n_sets"; default = 8, min = 2, max = 100)
            np = _desktop_integer(request, "profiles_per_set"; default = 2, min = 2, max = 6)
            res = choice_design(factors; n_sets = ns, profiles_per_set = np, seed = seed)
            res.table, "Choice Design ($(res.n_sets) sets × $(res.profiles_per_set) profiles, $(res.attributes) attributes)"
        elseif kind == "maxdiff"
            ni = _desktop_integer(request, "n_items"; default = 7, min = 3, max = 40)
            ss = _desktop_integer(request, "set_size"; default = 3, min = 2, max = ni - 1)
            ns = _desktop_integer(request, "n_sets"; default = 7, min = 2, max = 100)
            res = maxdiff_design(; n_items = ni, set_size = ss, n_sets = ns, seed = seed)
            res.table, "MaxDiff Design ($(res.n_items) items, $(res.n_sets) sets of $(res.set_size))"
        elseif kind in ("constant_stress_alt", "alt")
            tu = _desktop_integer(request, "total_units"; default = 30, min = 6, max = 10000)
            nl = _desktop_integer(request, "n_levels"; default = 3, min = 2, max = 5)
            alloc = Symbol(lowercase(strip(_desktop_string(request, "allocation"; default = "compromise"))))
            alloc in (:compromise, :equal) || (alloc = :compromise)
            res = alt_design(factors; total_units = tu, n_levels = nl, allocation = alloc,
                             constant_stress = (kind == "constant_stress_alt"))
            res.table, "$(kind == "constant_stress_alt" ? "Constant Stress ALT" : "Accelerated Life Test") ($(res.total_units) units across $(res.n_rows) stress settings)"
        elseif kind == "nonlinear"
            nm = Symbol(lowercase(strip(_desktop_string(request, "nl_model"; default = "michaelis_menten"))))
            nm in (:michaelis_menten, :logistic, :exponential) || (nm = :michaelis_menten)
            nr = _desktop_integer(request, "runs"; default = 12, min = 4, max = 500)
            res = nonlinear_design(factors; model = nm, runs = nr, seed = seed)
            res.table, "Nonlinear D-Optimal Design ($(res.model), $(res.runs) runs)"
        elseif kind == "msa"
            np = _desktop_integer(request, "parts"; default = 5, min = 2, max = 100)
            no = _desktop_integer(request, "operators"; default = 3, min = 1, max = 30)
            nr = _desktop_integer(request, "replicates"; default = 2, min = 1, max = 20)
            nst = _desktop_boolean(request, "nested"; default = false)
            res = msa_design(; parts = np, operators = no, replicates = nr, nested = nst, seed = seed)
            res.table, "MSA $(nst ? "Nested" : "Crossed") Design ($(res.parts) parts × $(res.operators) operators × $(res.replicates) reps = $(res.runs) runs)"
        elseif kind == "go_ssd"
            gs = _desktop_integer(request, "group_size"; default = 4, min = 2, max = 4)
            res = go_ssd_design(factors; group_size = gs)
            res.table, "GO-SSD ($(res.factors) factors in $(res.groups) orthogonal groups, $(res.runs) runs)"
        elseif kind == "covering_array"
            st = _desktop_integer(request, "strength"; default = 2, min = 2, max = 3)
            lv = _desktop_integer(request, "levels"; default = 3, min = 2, max = 6)
            res = covering_array_design(factors; strength = st, levels = lv, seed = seed)
            return res.table, "Covering Array (strength t=$(res.strength), $(res.factors) factors, $(res.runs) runs, $(res.uncovered) uncovered)"
        else
            throw(ArgumentError("Unknown classical DOE kind '$kind'."))
        end
end

function _desktop_classical_doe(request::AbstractDict, operation::String)
    if operation == "classical_doe_choices"
        k = _desktop_integer(request, "k"; min = 2, max = 30)
        choices = screening_designs(k)
        return Dict{String,Any}(
            "choices" => [Dict{String,Any}(
                "index" => i,
                "runs" => c.runs,
                "kind" => string(c.type),
                "resolution" => c.resolution,
                "label" => c.type === :plackett_burman ?
                    "Plackett-Burman ($(c.runs) runs)" :
                    "Fractional Factorial ($(c.runs) runs, Res $(c.resolution))",
            ) for (i, c) in enumerate(choices)],
        )
    elseif operation == "classical_doe_preview"
        dt, notes = _desktop_classical_doe_build(request)
        _CLASSICAL_DOE_PREVIEW[] = dt
        return _classical_doe_preview_payload(dt, notes)
    elseif operation == "classical_doe_table"
        dt = if haskey(request, "kind")
            built, _ = _desktop_classical_doe_build(request)
            _CLASSICAL_DOE_PREVIEW[] = built
            built
        else
            _CLASSICAL_DOE_PREVIEW[]
        end
        dt === nothing && throw(ArgumentError("Generate a design preview before making the table."))
        published = deepcopy(dt)
        log = copy(SESSION[].script)
        idx = findfirst(s -> s.name == "DOE Dialog", published.table_scripts)
        idx === nothing || push!(log, published.table_scripts[idx].source)
        SESSION[] = Session(published, published.name, log)
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("created_table" => true, "name" => published.name,
                                "rows" => n_rows(published), "cols" => n_cols(published))
    end
    throw(ArgumentError("Unknown classical DOE operation '$operation'."))
end
