# Global Data Filter changes row states, independently of the read-only table
# filter view. The enabled Select / Show / Include modes own only their flag.
# QingFeng choices where JMP runtime evidence is unavailable: disabling a mode
# leaves its flag unchanged; clearing all values clears enabled flags.

struct _DesktopDataFilterBaseline
    states::RowStates
    names::Vector{String}
    data::Vector{Any}
    row_layout::Vector{UInt8}
end

struct _DesktopDataFilterSession
    table::DataTable
    generation::Int
    config::Dict{String,Any}
    baseline::Union{Nothing,_DesktopDataFilterBaseline}
end

const _DESKTOP_DATA_FILTER_SESSION = Ref{Union{Nothing,_DesktopDataFilterSession}}(nothing)

const _DESKTOP_DATA_FILTER_FLAGS = ("invert", "select", "show", "include", "restore",
    "auto_clear", "conditional", "grouped_by_and", "show_histograms", "show_counts",
    "floating", "show_controls", "show_modes")

# Set when a table script opened the filter; the next snapshot reports it once.
const _DESKTOP_DATA_FILTER_OPEN = Ref(false)

_desktop_data_filter_defaults() = Dict{String,Any}(
    "terms" => Any[], "join" => "and", "invert" => false,
    "select" => true, "show" => false, "include" => false, "restore" => false,
    "auto_clear" => false, "conditional" => false, "grouped_by_and" => false,
    "show_histograms" => true, "show_counts" => true, "floating" => false,
    "show_controls" => true, "show_modes" => true, "favorites" => Any[])

function _desktop_data_filter_session(table)
    state = _DESKTOP_DATA_FILTER_SESSION[]
    return state !== nothing && state.table === table &&
        state.generation == _DESKTOP_TABLE_GENERATION[] ? state : nothing
end

function _desktop_data_filter_saved_config(table)
    saved = get(table.metadata, "desktop_data_filter", nothing)
    saved isa AbstractDict || return nothing
    config = Dict{String,Any}(String(k) => deepcopy(v) for (k, v) in saved)
    # The baseline is deliberately never serialized. Opening a saved document
    # restores the controls and row states independently, without applying them.
    state = _desktop_data_filter_session(table)
    config["restore"] = state !== nothing && state.baseline !== nothing
    return config
end

function _desktop_data_filter_take_open()
    open = _DESKTOP_DATA_FILTER_OPEN[]
    _DESKTOP_DATA_FILTER_OPEN[] = false
    return open
end

function _desktop_data_filter_snapshot()
    table = SESSION[].table
    return table === nothing ? nothing : _desktop_data_filter_saved_config(table)
end

_desktop_data_filter_is_range(col) =
    col.modeling_type === :Continuous && nonmissingtype(eltype(col.data)) <: Real

function _desktop_data_filter_bound(term, key)
    value = get(term, key, nothing)
    value === nothing && return nothing
    value isa Real && isfinite(value) || throw(ArgumentError("Range value cannot be missing."))
    return Float64(value)
end

function _desktop_data_filter_favorites(value)
    value isa AbstractVector && length(value) <= 64 || throw(ArgumentError("Invalid favorites."))
    seen = Set{String}()
    out = Any[]
    for item in value
        item isa AbstractDict || throw(ArgumentError("Invalid favorites."))
        name = _desktop_string(item, "name")
        name in seen && throw(ArgumentError("The specified name is already taken."))
        push!(seen, name)
        terms = get(item, "terms", Any[])
        terms isa AbstractVector && length(terms) <= 64 || throw(ArgumentError("Invalid favorites."))
        push!(out, Dict{String,Any}("name" => name, "terms" => deepcopy(collect(Any, terms))))
    end
    return out
end

# Groups follow the reference AND / OR buttons: columns inside one group are
# combined with AND and the groups with OR. "Grouped by AND" swaps the two
# (Inferred from the option name; no runtime evidence). Requests without group
# numbers keep the earlier single `join` meaning.
function _desktop_data_filter_config(table, request; omit_missing_saved_columns::Bool = false)
    config = _desktop_data_filter_defaults()
    saved = _desktop_data_filter_saved_config(table)
    saved === nothing || merge!(config, saved)
    for key in keys(_desktop_data_filter_defaults())
        haskey(request, key) && (config[key] = request[key])
    end
    terms = config["terms"]
    terms isa AbstractVector && length(terms) <= 64 || throw(ArgumentError("Invalid data filters."))
    joiner = _desktop_string(config, "join")
    joiner in ("and", "or") || throw(ArgumentError("Invalid filter combination."))
    for key in _DESKTOP_DATA_FILTER_FLAGS
        config[key] = _desktop_boolean(config, key)
    end
    config["favorites"] = _desktop_data_filter_favorites(config["favorites"])

    n = n_rows(table)
    groups = Any[]
    normalized = Any[]
    seen = Set{String}()
    group_ids = Dict{Int,Int}()
    members = Vector{Vector{BitVector}}()
    condition = trues(n)
    for (position, term) in enumerate(terms)
        term isa AbstractDict || throw(ArgumentError("Invalid column filter."))
        name = _desktop_string(term, "column")
        # Ordinary column edits can leave persisted criteria referring to an
        # old name. Opening/closing the controls must remain possible without
        # replaying or changing those criteria. Explicit requests still fail
        # for a missing column, so accidental bad requests cannot be applied.
        if omit_missing_saved_columns && !haskey(request, "terms") && !has_column(table, name)
            continue
        end
        name in seen && throw(ArgumentError("Duplicate filter column '$name'."))
        push!(seen, name)
        has_column(table, name) || throw(ArgumentError("No column named '$name'."))
        col = column(table, name)
        raw_group = haskey(term, "group") ? _desktop_integer(term, "group"; max = typemax(Int)) :
            joiner == "or" ? position : 1
        group = get!(group_ids, raw_group, length(group_ids) + 1)
        group > length(members) && push!(members, BitVector[])
        values = _desktop_names(term, "values"; default = String[])
        all(v -> v == "m:" || startswith(v, "v:"), values) || throw(ArgumentError("Invalid filter values."))
        search = _desktop_string(term, "search"; default = "", empty = true)
        low = _desktop_data_filter_bound(term, "low")
        high = _desktop_data_filter_bound(term, "high")
        matched = nothing
        if isempty(values) && _desktop_data_filter_is_range(col)
            finite = Float64[Float64(x) for x in col.data if !ismissing(x) && isfinite(x)]
            lo, hi = isempty(finite) ? (0.0, 0.0) : extrema(finite)
            bins = zeros(Int, hi > lo ? 20 : 1)
            for x in finite
                bins[hi > lo ? clamp(floor(Int, (x - lo) / (hi - lo) * 20) + 1, 1, 20) : 1] += 1
            end
            if low !== nothing || high !== nothing
                matched = BitVector(map(x -> !ismissing(x) && (low === nothing || x >= low) &&
                    (high === nothing || x <= high), col.data))
            end
            push!(groups, Dict("column" => name, "kind" => "range", "group" => group,
                "min" => lo, "max" => hi, "bins" => bins, "count" => length(finite)))
            push!(normalized, Dict{String,Any}("column" => name, "values" => values, "search" => search,
                "group" => group, "low" => low, "high" => high))
        else
            row_keys = _desktop_level_key.(col.data)
            isempty(values) || (matched = BitVector(map(in(Set(values)), row_keys)))
            counts = Dict{String,Int}()
            for (row, key) in enumerate(row_keys)
                config["conditional"] && !condition[row] && continue
                counts[key] = get(counts, key, 0) + 1
            end
            for key in values
                haskey(counts, key) || (counts[key] = 0)
            end
            ordered = sort!(collect(keys(counts)))
            candidates = filter(k -> k in values || occursin(lowercase(search),
                lowercase(k == "m:" ? "Missing 缺失" : k[3:end])), ordered)
            shown = candidates[1:min(end, 1000)]
            push!(groups, Dict("column" => name, "kind" => "levels", "group" => group,
                "count" => length(ordered),
                "truncated" => length(candidates) > 1000,
                "levels" => [Dict("key" => k, "label" => k == "m:" ? "" : k[3:end],
                    "missing" => k == "m:", "count" => counts[k]) for k in shown]))
            push!(normalized, Dict{String,Any}("column" => name, "values" => values, "search" => search,
                "group" => group))
        end
        if matched !== nothing
            push!(members[group], matched)
            condition .&= matched
        end
    end
    by_and = config["grouped_by_and"]
    group_masks = BitVector[reduce(by_and ? (.|) : (.&), m) for m in members if !isempty(m)]
    active = !isempty(group_masks)
    mask = active ? reduce(by_and ? (.&) : (.|), group_masks) : trues(n)
    active && config["invert"] && (mask = .!mask)
    config["terms"] = normalized
    return config, groups, mask, active
end

# ---------------------------------------------------------------------------
# Script text: Save Script / Save Where Clause, and replaying a saved script.
# ---------------------------------------------------------------------------

_desktop_data_filter_colref(name) =
    occursin(r"^[\p{L}_][\p{L}\p{N}_ ]*$", name) && !endswith(name, ' ') ? ":" * name :
        ":" * script_string(name) * "n"

_desktop_data_filter_number(x) = isinteger(x) && abs(x) < 1e15 ? string(Int(x)) : string(x)

function _desktop_data_filter_literal(col, key)
    numeric = nonmissingtype(eltype(col.data)) <: Real
    key == "m:" && return numeric ? "." : "\"\""
    return numeric ? key[3:end] : script_string(key[3:end])
end

# One condition per active column; `list` writes `:col == {a, b}` as the
# reference filter script does, otherwise an explicit OR usable in Select Where.
function _desktop_data_filter_condition(table, term; list::Bool)
    ref = _desktop_data_filter_colref(term["column"])
    values = term["values"]
    if !isempty(values)
        col = column(table, term["column"])
        literals = [_desktop_data_filter_literal(col, v) for v in values]
        length(literals) == 1 && return "$ref == $(literals[1])"
        list && return "$ref == {" * join(literals, ", ") * "}"
        return "(" * join(["$ref == $v" for v in literals], " | ") * ")"
    end
    low, high = get(term, "low", nothing), get(term, "high", nothing)
    low === nothing && high === nothing && return nothing
    low == high && return "$ref == $(_desktop_data_filter_number(low))"
    parts = String[]
    low === nothing || push!(parts, "$ref >= $(_desktop_data_filter_number(low))")
    high === nothing || push!(parts, "$ref <= $(_desktop_data_filter_number(high))")
    return join(parts, " & ")
end

function _desktop_data_filter_script(table, config)
    parts = String[]
    modes = String[]
    config["select"] || push!(modes, "Select(0)")
    config["show"] && push!(modes, "Show(1)")
    config["include"] && push!(modes, "Include(1)")
    config["conditional"] && push!(parts, "Conditional")
    isempty(modes) || push!(parts, "Mode(" * join(modes, ", ") * ")")
    config["invert"] && push!(parts, "Inverse(1)")
    config["restore"] && push!(parts, "Save and restore current row states(1)")
    config["auto_clear"] && push!(parts, "Auto clear(1)")
    config["grouped_by_and"] && push!(parts, "Grouped by AND(1)")
    config["show_histograms"] || push!(parts, "Show Histograms and Bars(0)")
    config["show_counts"] || push!(parts, "Show Counts(0)")
    config["floating"] && push!(parts, "Use Floating Window(1)")
    config["show_controls"] || push!(parts, "Show Controls(0)")
    config["show_modes"] || push!(parts, "Show Modes(0)")
    terms = config["terms"]
    for group in unique(t["group"] for t in terms)
        inside = [t for t in terms if t["group"] == group]
        items = ["columns(" * join([_desktop_data_filter_colref(t["column"]) for t in inside], ", ") * ")"]
        for t in inside
            condition = _desktop_data_filter_condition(table, t; list = true)
            condition === nothing || push!(items, "Where($condition)")
        end
        push!(parts, "Add Filter(" * join(items, ", ") * ")")
    end
    return "Current Data Table() << Data Filter(" * join(parts, ", ") * ");"
end

function _desktop_data_filter_where(table, config)
    terms = config["terms"]
    by_and = config["grouped_by_and"]
    clauses = String[]
    for group in unique(t["group"] for t in terms)
        conditions = filter(!isnothing, [_desktop_data_filter_condition(table, t; list = false)
            for t in terms if t["group"] == group])
        isempty(conditions) && continue
        push!(clauses, length(conditions) == 1 ? conditions[1] :
            "(" * join(conditions, by_and ? " | " : " & ") * ")")
    end
    isempty(clauses) && return ""
    text = join(clauses, by_and ? " & " : " | ")
    length(clauses) == 1 && startswith(text, "(") && endswith(text, ")") && (text = text[2:end-1])
    config["invert"] && (text = "!(" * text * ")")
    return "Select Where($text);"
end

_desktop_data_filter_flag(args) = isempty(args) || !(args[1] isa Real && args[1] == 0)

function _desktop_data_filter_script_key(col, literal)
    literal isa Expr && literal.head === :call && literal.args[1] === :ismissing && return "m:"
    if nonmissingtype(eltype(col.data)) <: Real
        number = literal isa Real ? Float64(literal) : tryparse(Float64, string(literal))
        number === nothing && return "m:"
        index = findfirst(x -> !ismissing(x) && x == number, col.data)
        return _desktop_level_key(index === nothing ? number : col.data[index])
    end
    return "v:" * (literal isa Real ? _desktop_data_filter_number(literal) : string(literal))
end

function _desktop_data_filter_script_where!(table, term_of, expr)
    unsupported() = throw(ArgumentError("The WHERE clause has not been correctly specified."))
    expr isa Expr && expr.head === :call || unsupported()
    op = expr.args[1]
    if op === :and
        foreach(part -> _desktop_data_filter_script_where!(table, term_of, part), expr.args[2:end])
        return
    end
    length(expr.args) >= 2 && expr.args[2] isa Expr && expr.args[2].head === :col || unsupported()
    name = String(expr.args[2].args[1])
    haskey(term_of, name) || throw(ArgumentError("Filter columns have not been correctly specified."))
    term = term_of[name]
    col = column(table, name)
    if op === :ismissing
        push!(term["values"], "m:")
        return
    end
    length(expr.args) == 3 || unsupported()
    value = expr.args[3]
    if op === :equal && value isa Expr && value.head === :list
        append!(term["values"], [_desktop_data_filter_script_key(col, v) for v in value.args])
    elseif op === :equal && _desktop_data_filter_is_range(col) && value isa Real
        term["low"] = term["high"] = Float64(value)
    elseif op === :equal
        push!(term["values"], _desktop_data_filter_script_key(col, value))
    elseif op === :greaterorequal && value isa Real
        term["low"] = Float64(value)
    elseif op === :lessorequal && value isa Real
        term["high"] = Float64(value)
    else
        unsupported()
    end
    return
end

"""
Return the Data Filter configuration described by `source` when it is a single
`table << Data Filter(...)` statement, otherwise `nothing`.
"""
function _desktop_data_filter_from_script(table, source::AbstractString)
    table === nothing && return nothing
    occursin(r"<<\s*Data\s*Filter\s*\("i, source) || return nothing
    expr = try
        parse_script(source)
    catch
        return nothing
    end
    while expr isa AbstractVector || (expr isa Expr && expr.head in (:block, :glue, :toplevel))
        items = expr isa AbstractVector ? expr : expr.args
        length(items) == 1 || return nothing
        expr = items[1]
    end
    expr isa Expr && expr.head === :send || return nothing
    call = expr.args[2]
    call isa Expr && call.head === :call && call.args[1] === :datafilter || return nothing
    config = _desktop_data_filter_defaults()
    saved = _desktop_data_filter_saved_config(table)
    saved === nothing || (config["favorites"] = get(saved, "favorites", Any[]))
    options = Dict(:inverse => "invert", :saveandrestorecurrentrowstates => "restore", :autoclear => "auto_clear", :conditional => "conditional",
        :groupedbyand => "grouped_by_and", :showhistogramsandbars => "show_histograms",
        :showcounts => "show_counts", :usefloatingwindow => "floating",
        :showcontrols => "show_controls", :showmodes => "show_modes")
    terms = Any[]
    group = 0
    for item in call.args[2:end]
        if item isa Symbol
            haskey(options, item) && (config[options[item]] = true)
            continue
        end
        item isa Expr && item.head === :call || continue
        head, args = item.args[1], item.args[2:end]
        if haskey(options, head)
            config[options[head]] = _desktop_data_filter_flag(args)
        elseif head === :mode
            for mode in args
                mode isa Expr && mode.head === :call && mode.args[1] in (:select, :show, :include) || continue
                config[String(mode.args[1])] = _desktop_data_filter_flag(mode.args[2:end])
            end
        elseif head === :addfilter
            group += 1
            term_of = Dict{String,Any}()
            for part in args
                part isa Expr && part.head === :call || continue
                if part.args[1] === :columns
                    for ref in part.args[2:end]
                        ref isa Expr && ref.head === :col ||
                            throw(ArgumentError("Filter columns have not been correctly specified."))
                        name = String(ref.args[1])
                        has_column(table, name) || throw(ArgumentError("No column named '$name'."))
                        term = Dict{String,Any}("column" => name, "values" => String[], "search" => "", "group" => group)
                        term_of[name] = term
                        push!(terms, term)
                    end
                elseif part.args[1] === :where
                    length(part.args) == 2 || throw(ArgumentError("The WHERE clause has not been correctly specified."))
                    _desktop_data_filter_script_where!(table, term_of, part.args[2])
                end
            end
        end
    end
    for term in terms
        unique!(term["values"])
    end
    config["terms"] = terms
    return config
end

function _desktop_data_filter_run_script(table, config)
    request = copy(config)
    request["action"] = "apply"
    request["table_generation"] = _DESKTOP_TABLE_GENERATION[]
    result = _desktop_data_filter(request)
    _DESKTOP_DATA_FILTER_OPEN[] = true
    return "Data Filter: $(result["matched_count"]) of $(result["total_rows"]) row(s) match."
end

function _desktop_data_filter_baseline(table)
    return _DesktopDataFilterBaseline(copy(table.row_states), column_names(table),
        Any[copy(c.data) for c in table.columns], table.row_states.marker)
end

function _desktop_data_filter_check_baseline(table, baseline)
    # Tables have no persistent row IDs. Reject restoration conservatively
    # after data edits or row-layout changes rather than restore flags to the
    # wrong records. The marker-vector identity also detects permutations or
    # delete/add operations on otherwise identical rows. Ordinary state edits
    # are allowed and full restoration includes labels, colors and markers.
    safe = length(baseline.states) == n_rows(table) &&
        baseline.row_layout === table.row_states.marker &&
        baseline.names == column_names(table) &&
        all(isequal(c.data, old) for (c, old) in zip(table.columns, baseline.data))
    safe || throw(ArgumentError("The data or row layout changed after saving row states. Close the Data Filter with restore disabled."))
    return nothing
end

function _desktop_data_filter_changes(before, after)
    changed = falses(length(before))
    for field in (:selected, :hidden, :excluded, :labeled, :color, :marker)
        changed .|= getfield(before, field) .!= getfield(after, field)
    end
    return count(changed), before.excluded != after.excluded
end

function _desktop_data_filter(request)
    table = _desktop_current_table(request)
    action = _desktop_string(request, "action"; default = "read")
    action in ("read", "apply", "options", "save_script", "close") || throw(ArgumentError("Invalid data filter action."))
    config, groups, mask, active = _desktop_data_filter_config(table, request;
        omit_missing_saved_columns = action in ("read", "close"))
    state = _desktop_data_filter_session(table)
    changed_count = 0
    model_changed = false
    metadata_changed = false
    if action == "apply"
        baseline = nothing
        if config["restore"]
            if state !== nothing && state.baseline !== nothing
                _desktop_data_filter_check_baseline(table, state.baseline)
                baseline = state.baseline
            else
                baseline = _desktop_data_filter_baseline(table)
            end
        end
        after = copy(table.row_states)
        config["select"] && (after.selected = active ? copy(mask) : falses(n_rows(table)))
        config["show"] && (after.hidden = .!mask)
        config["include"] && (after.excluded = .!mask)
        changed_count, model_changed = _desktop_data_filter_changes(table.row_states, after)
        saved = deepcopy(config)
        metadata_changed = !isequal(get(table.metadata, "desktop_data_filter", nothing), saved)
        next_state = _DesktopDataFilterSession(table, _DESKTOP_TABLE_GENERATION[], deepcopy(config), baseline)
        # Publish only after all validation and staging succeeded. Keep the
        # unrelated state vectors intact, including the baseline's layout guard.
        if changed_count > 0
            table.row_states.selected = after.selected
            table.row_states.hidden = after.hidden
            table.row_states.excluded = after.excluded
        end
        metadata_changed && (table.metadata["desktop_data_filter"] = saved)
        _DESKTOP_DATA_FILTER_SESSION[] = next_state
    elseif action == "options"
        # Display options are saved without touching any row state.
        saved = deepcopy(config)
        if state === nothing
            previous = get(table.metadata, "desktop_data_filter", nothing)
            previous isa AbstractDict && haskey(previous, "terms") ?
                (saved["terms"] = deepcopy(previous["terms"])) : (saved["terms"] = Any[])
            for key in ("invert", "select", "show", "include", "join")
                previous isa AbstractDict && haskey(previous, key) && (saved[key] = previous[key])
            end
        end
        metadata_changed = !isequal(get(table.metadata, "desktop_data_filter", nothing), saved)
        metadata_changed && (table.metadata["desktop_data_filter"] = saved)
    elseif action == "save_script"
        name = _desktop_string(request, "script_name")
        kind = _desktop_string(request, "script_kind"; default = "script")
        source = kind == "where" ? _desktop_data_filter_where(table, config) :
            _desktop_data_filter_script(table, config)
        isempty(source) && throw(ArgumentError("No filter column has been defined."))
        index = findfirst(script -> script.name == name, table.table_scripts)
        entry = TableScript(name, source)
        index === nothing ? push!(table.table_scripts, entry) : (table.table_scripts[index] = entry)
        metadata_changed = true
    elseif action == "close"
        if config["restore"] && state !== nothing && state.baseline !== nothing
            _desktop_data_filter_check_baseline(table, state.baseline)
            after = copy(state.baseline.states)
            changed_count, model_changed = _desktop_data_filter_changes(table.row_states, after)
            changed_count > 0 && (table.row_states = after)
        end
        _DESKTOP_DATA_FILTER_SESSION[] = nothing
        # Keep the saved settings; only this session's restore option expires.
        config["restore"] = false
    end
    model_changed && _desktop_clear_report!()
    ids = findall(mask)
    return Dict{String,Any}("table_generation" => _DESKTOP_TABLE_GENERATION[],
        "config" => config, "groups" => groups, "matched_count" => length(ids),
        "total_rows" => n_rows(table), "matching_rows" => ids[1:min(end, 20)],
        "truncated" => length(ids) > 20, "active" => active,
        "changed_count" => changed_count, "model_changed" => model_changed,
        "metadata_changed" => metadata_changed, "closed" => action == "close",
        "script" => _desktop_data_filter_script(table, config),
        "where" => _desktop_data_filter_where(table, config))
end
