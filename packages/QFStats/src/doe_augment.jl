# Fixed-run augmentation. Existing observations never participate in exchange.
function _augmentation_rows(table::DataTable, factors)
    isempty(factors) && throw(ArgumentError("Select at least one factor."))
    allunique(getfield.(factors, :name)) || throw(ArgumentError("Factor names must be unique."))
    for f in factors
        f.kind in (:continuous, :categorical, :discrete_numeric) && f.changes == :easy ||
            throw(ArgumentError("Augmentation currently supports easy-to-change continuous, categorical and discrete numeric factors."))
        has_column(table, f.name) || throw(ArgumentError("Missing factor column $(f.name)."))
        if f.kind == :continuous
            isfinite(f.low) && isfinite(f.high) && f.low < f.high || throw(ArgumentError("$(f.name): invalid range."))
        else
            length(f.levels) >= 2 && allunique(f.levels) || throw(ArgumentError("$(f.name): specify distinct levels."))
        end
    end
    included = findall(!, table.row_states.excluded)
    isempty(included) && throw(ArgumentError("The source needs at least one non-excluded run."))
    rows = Vector{Float64}[]
    for r in included
        row = Float64[]
        for f in factors
            value = column(table, f.name).data[r]
            ismissing(value) && throw(ArgumentError("$(f.name), row $r: missing factor setting."))
            if f.kind == :continuous
                value isa Real && !(value isa Bool) && isfinite(value) || throw(ArgumentError("$(f.name), row $r: expected a finite number."))
                f.low <= value <= f.high || throw(ArgumentError("$(f.name), row $r: setting outside the factor range."))
                push!(row, _code_cont(f, value))
            else
                idx = f.kind == :categorical ? findfirst(==(string(value)), f.levels) : findfirst(==(value), parse.(Float64, f.levels))
                idx === nothing && throw(ArgumentError("$(f.name), row $r: unknown factor level."))
                push!(row, Float64(idx))
            end
        end
        push!(rows, row)
    end
    return rows
end

"""
    augment_design(table, factors, terms; runs, responses=[], criterion=:d,
                   starts=10, seed=nothing, run_order=:randomize, grid=5)

Append `runs` D- or I-optimal trials to a copy of `table`. Existing rows,
responses, column properties, scripts and row states are preserved. Only new
trials are optimized and reordered. Excluded rows are retained in the table
but omitted from the information matrix (`DesignResult.rows`). The criterion
uses the same finite candidate grid as `custom_design`.
"""
function augment_design(table::DataTable, factors::AbstractVector{DOEFactor}, terms::AbstractVector{ModelTerm};
                        runs::Integer, responses = DOEResponse[], criterion::Symbol = :d,
                        starts::Integer = 10, seed = nothing, run_order::Symbol = :randomize, grid::Integer = 5)
    runs >= 1 || throw(ArgumentError("Add at least one run."))
    fixed = _augmentation_rows(table, factors)
    # Numeric nominal columns use discrete_numeric to retain their storage type.
    for f in factors
        c = column(table, f.name)
        (f.kind == :categorical) == (c.data_type == :Character) ||
            throw(ArgumentError("$(f.name): use categorical for text and continuous/discrete numeric for numeric columns."))
    end
    facs, rows = _optimal_rows(factors, terms; runs = length(fixed) + runs, criterion, starts, seed, grid, fixed_rows = fixed)
    added = rows[length(fixed)+1:end]
    added, patterns = _run_order!(added, [_pattern(facs, r) for r in added], run_order, seed)
    rows = vcat(fixed, added)
    dt = deepcopy(table)
    newdata = [Dict(f.name => _natural(f, row[i]) for (i, f) in enumerate(facs)) for row in added]
    statements = add_rows!(dt, newdata)
    # A mixed row Dict has Any values; rebuild columns with typed appended
    # vectors so numeric columns (including all-missing responses) stay numeric.
    for (j, original) in enumerate(table.columns)
        fi = findfirst(f -> f.name == original.name, facs)
        values = fi === nothing ? fill(missing, runs) : facs[fi].kind == :categorical ?
            String[_natural(facs[fi], row[fi]) for row in added] : Float64[_natural(facs[fi], row[fi]) for row in added]
        dt.columns[j] = Column(original.name, vcat(original.data, values), original.modeling_type,
            original.data_type, dt.columns[j].properties)
    end
    dt.name = table.name * " - Augmented"
    # Keep original factor settings and measurements verbatim; encode the chosen
    # analysis model consistently for future fitting.
    for f in facs
        set_modeling_type!(dt, f.name, f.kind == :continuous ? :Continuous : :Nominal)
    end
    marker = "Design Stage"
    while has_column(dt, marker); marker *= " (Augment)"; end
    add_column!(dt, Column(marker, vcat(fill("Original", n_rows(table)), fill("Added", runs))))
    ms = chop(model_script(facs, terms, responses)) * ", Run());"
    model_name = "Augmented Model"
    while any(s -> s.name == model_name, dt.table_scripts); model_name *= " (new)"; end
    isempty(responses) || push!(dt.table_scripts, TableScript(model_name, ms))
    info = Dict{Symbol,Any}(:original_runs => n_rows(table), :included_runs => length(fixed),
        :added_runs => Int(runs), :runs => n_rows(dt), :criterion => criterion, :starts => Int(starts), :stage_column => marker)
    dt.metadata["augmentation"] = Dict("original_runs" => n_rows(table), "included_runs" => length(fixed),
        "added_runs" => Int(runs), "criterion" => string(criterion), "starts" => Int(starts),
        "seed" => seed, "run_order" => string(run_order), "stage_column" => marker,
        "factors" => [Dict("name" => f.name, "kind" => string(f.kind), "low" => f.low, "high" => f.high, "levels" => f.levels) for f in facs],
        "terms" => [Dict("factors" => t.factors, "powers" => t.powers) for t in terms])
    return DesignResult(kind = :augment, label = "Augment Design", factors = facs, responses = collect(responses),
        terms = collect(terms), rows = rows, patterns = [_pattern(facs, r) for r in rows], table = dt,
        script = join(statements, "\n"), model_script = ms, info = info)
end
