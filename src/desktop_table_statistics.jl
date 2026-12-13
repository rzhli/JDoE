# Header summaries are read-only and use every matching source row, regardless
# of pagination. Hidden rows are included; exclusion and selection are explicit.
function _desktop_table_summary(request)
    table = _desktop_current_table(request)
    terms = get(request, "terms", Any[])
    terms isa AbstractVector && length(terms) <= 64 || throw(ArgumentError("Invalid table filters."))
    join = _desktop_string(request, "join"; default="and")
    join in ("and", "or") || throw(ArgumentError("Invalid filter combination."))
    invert = _desktop_boolean(request, "invert"; default=false)
    include_excluded = _desktop_boolean(request, "include_excluded"; default=true)
    track_selection = _desktop_boolean(request, "track_selection"; default=false)
    bins = _desktop_integer(request, "bins"; default=10, min=1, max=50)
    mask = join == "and" ? trues(n_rows(table)) : falses(n_rows(table))
    active = false
    seen = Set{String}()
    for term in terms
        term isa AbstractDict || throw(ArgumentError("Invalid column filter."))
        name = _desktop_string(term, "column")
        name in seen && throw(ArgumentError("Duplicate filter column '$name'."))
        push!(seen, name)
        col = column(table, name)
        values = _desktop_names(term, "values"; default=String[])
        all(v -> v == "m:" || startswith(v, "v:"), values) || throw(ArgumentError("Invalid filter values."))
        if !isempty(values)
            active = true
            accepted = Set(values)
            matches = map(x -> _desktop_level_key(x) in accepted, col.data)
            join == "and" ? (mask .&= matches) : (mask .|= matches)
        end
    end
    active || (mask .= true)
    active && invert && (mask .= .!mask)
    include_excluded || (mask .&= .!table.row_states.excluded)
    track_selection && (mask .&= table.row_states.selected)
    rows = findall(mask)
    limited = n_rows(table) > 1_000_000
    sel_mask = table.row_states.selected
    Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "rows"=>length(rows),
        "selected_rows"=>count(r -> sel_mask[r], rows),
        "limited"=>limited, "columns"=>limited ? Any[] :
            [JDoEStats.table_column_summary(c, rows; bins, selected=sel_mask) for c in table.columns])
end

function _op_select_summary_bar(request::DesktopObject, ::String)
    table = _desktop_current_table(request)
    colname = _desktop_string(request, "column")
    col = column(table, colname)
    kind = lowercase(strip(_desktop_string(request, "kind")))
    add = _desktop_boolean(request, "add"; default = false)
    nr = n_rows(table)
    matched = falses(nr)
    if kind == "continuous"
        lo = Float64(get(request, "low", -Inf))
        hi = Float64(get(request, "high", Inf))
        is_top = _desktop_boolean(request, "is_top"; default = false)
        tol = max(abs(hi - lo), 1.0) * 1e-9
        for i in 1:nr
            v = col.data[i]
            (v isa Real && !(v isa Bool) && isfinite(v)) || continue
            fv = Float64(v)
            if is_top ? (fv >= lo - tol && fv <= hi + tol) : (fv >= lo - tol && fv < hi)
                matched[i] = true
            end
        end
    else
        label = _desktop_string(request, "label"; default = "", empty = true)
        for i in 1:nr
            v = col.data[i]
            ismissing(v) && continue
            string(v) == label && (matched[i] = true)
        end
    end
    sel = table.row_states.selected
    if !add && sel == matched
        fill!(sel, false)
    elseif add
        sel .|= matched
    else
        sel .= matched
    end
    return Dict{String,Any}("matched" => count(matched), "selected" => count(sel))
end

function _op_color_cells(request::DesktopObject, ::String)
    table = _desktop_current_table(request)
    color = strip(_desktop_string(request, "color"; default = "", empty = true))
    cols = _desktop_names(request, "columns"; default = String[])
    row = _desktop_integer(request, "row"; default = 0, min = 0)
    use_selected_rows = _desktop_boolean(request, "selected_rows"; default = false)
    store = get!(table.metadata, "desktop_cell_colors", Dict{String,String}())
    target_rows = if use_selected_rows && any(table.row_states.selected)
        findall(table.row_states.selected)
    elseif row > 0
        [row]
    else
        Int[]
    end
    if isempty(target_rows)
        for c in cols
            key = "*:" * c
            if isempty(color)
                delete!(store, key)
                for k in collect(keys(store))
                    endswith(k, ":" * c) && delete!(store, k)
                end
            else
                store[key] = color
            end
        end
    else
        for r in target_rows, c in cols
            key = "$(r):$(c)"
            if isempty(color)
                delete!(store, key)
            else
                store[key] = color
            end
        end
    end
    return Dict{String,Any}("changed" => true, "count" => length(store))
end

const _ROW_STATISTIC_FUNCTIONS = Dict("mean"=>"Row Mean", "sum"=>"Row Sum",
    "min"=>"Row Minimum", "max"=>"Row Maximum", "median"=>"Row Median",
    "std"=>"Row Std Dev", "n"=>"Row N", "nmissing"=>"Row N Missing")

function _desktop_row_statistics(request, apply::Bool)
    table = _desktop_current_table(request)
    names = _desktop_names(request, "columns")
    !isempty(names) && length(unique(names)) == length(names) ||
        throw(ArgumentError("Choose distinct numeric columns."))
    for name in names
        column(table, name).data_type == :Numeric || throw(ArgumentError("'$name' is not numeric."))
    end
    statistic = _desktop_string(request, "statistic")
    haskey(_ROW_STATISTIC_FUNCTIONS, statistic) || throw(ArgumentError("Unknown row statistic."))
    name = _desktop_string(request, "name")
    has_column(table, name) && throw(ArgumentError("Column '$name' already exists. Choose a new result name."))
    skip = _desktop_boolean(request, "skip_missing"; default=true)
    formula = _ROW_STATISTIC_FUNCTIONS[statistic] * "(" * (skip ? "1" : "0") * ", " *
        join(JDoEData._colref.(names), ", ") * ")"
    # Preview and apply both evaluate the complete column before any mutation.
    values = evaluate_formula(table, formula)
    if apply
        add_column!(table, Column(name, values; data_type=:Numeric, modeling_type=:Continuous,
            properties=[Formula(formula)]))
        record!(SESSION[], "Data Table( " * script_string(table.name) * " ) << New Column( " *
            script_string(name) * ", Formula( " * formula * " ) );")
        _desktop_clear_report!()
    end
    Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "name"=>name, "formula"=>formula,
        "rows"=>length(values), "missing"=>count(ismissing, values), "applied"=>apply,
        "preview"=>[Dict("row"=>i, "value"=>ismissing(values[i]) ? nothing : values[i]) for i in 1:min(length(values), 8)])
end
