# Observed designs are read from the active table, never regenerated.
function _desktop_evaluate(request, operation)
    table = require_table(SESSION[])
    generation = _desktop_integer(request, "table_generation"; max=typemax(Int))
    table === _DESKTOP_TABLE_IDENTITY[] && generation == _DESKTOP_TABLE_GENERATION[] ||
        throw(ArgumentError("The data table has changed. Reopen Evaluate Design."))
    if operation == "evaluate_design_source"
        included = findall(!, table.row_states.excluded)
        columns = Any[]
        for col in table.columns
            values = [col.data[i] for i in included if !ismissing(col.data[i])]
            numeric = col.data_type == :Numeric
            finite = numeric ? Float64[v for v in values if v isa Real && !(v isa Bool) && isfinite(v)] : Float64[]
            lo, hi = isempty(finite) ? (nothing, nothing) : extrema(finite)
            push!(columns, Dict("name"=>string(col.name), "numeric"=>numeric,
                "low"=>lo, "high"=>hi, "eligible"=>!isempty(finite) && lo < hi))
        end
        return Dict("table_generation"=>generation, "columns"=>columns, "total_rows"=>n_rows(table),
            "excluded"=>count(table.row_states.excluded), "title"=>table.name,
            "saved_setup"=>get(table.metadata, "existing_design_evaluation", nothing))
    end
    raw = get(request, "factors", nothing)
    raw isa AbstractVector && 1 <= length(raw) <= 30 || throw(ArgumentError("Select 1–30 continuous factors."))
    factors = JDoEStats.DOEFactor[]
    for f in raw
        f isa AbstractDict || throw(ArgumentError("Each factor must be an object."))
        push!(factors, continuous_factor(_desktop_string(f, "name"), _doe_number(f, "low"), _doe_number(f, "high")))
    end
    block = _desktop_string(request, "block"; default="", empty=true)
    model = Symbol(_desktop_string(request, "model"; default="rsm"))
    power_mode = Symbol(_desktop_string(request, "power_mode"; default="effect"))
    magnitude = _doe_number(request, "magnitude"; default=3)
    rmse = _doe_number(request, "rmse"; default=1)
    alpha = _doe_number(request, "alpha"; default=.05)
    samples = _desktop_integer(request, "samples"; default=4096, min=128, max=65536)
    seed = _desktop_integer(request, "seed"; default=321)
    save_setup = _desktop_boolean(request, "save_setup"; default=false)
    language = Symbol(_desktop_string(request, "language"; default="en"))
    language in (:en, :zh) || throw(ArgumentError("language must be en or zh."))
    result = JDoEStats.evaluate_existing_design(table, factors; block, model, power_mode, magnitude, rmse, alpha, samples, seed)
    report = JDoEPlatforms.existing_design_report(result; language)
    setup = Dict{String,Any}(key=>deepcopy(request[key]) for key in
        ("factors", "block", "model", "power_mode", "magnitude", "rmse", "alpha", "samples", "seed") if haskey(request,key))
    changed = save_setup && get(table.metadata, "existing_design_evaluation", nothing) != setup
    changed && (table.metadata["existing_design_evaluation"] = setup)
    _record_report!(SESSION[], report)
    finite(x) = isfinite(x) ? x : nothing
    return Dict("table_generation"=>generation, "setup_saved"=>changed, "runs"=>result.n,
        "parameters"=>result.parameters, "rank"=>result.rank, "df_error"=>result.df_error,
        "rows"=>result.rows, "leverage"=>result.leverage, "terms"=>result.term_names,
        "relative_std_error"=>result.relative_std_error, "vif"=>finite.(result.vif), "ri2"=>finite.(result.ri2),
        "power"=>finite.(result.power), "coefficients"=>finite.(result.coefficients),
        "average_variance"=>result.average_variance, "variance_at_80"=>result.variance_at_80)
end
