# Row-menu commands operate on source-table row numbers, including rows outside
# the visible page. Every multi-step data change is staged before committing.
function _desktop_row_menu_columns(table, request; numeric=false)
    names = _desktop_names(request, "columns"; default=String[])
    isempty(names) && (names = column_names(table))
    isempty(names) && throw(ArgumentError("Choose at least one column."))
    cols = [column(table, name) for name in names]
    numeric && any(c -> data_type(c) != :Numeric, cols) &&
        throw(ArgumentError("Dominant selection requires numeric columns."))
    return cols
end

function _desktop_row_menu_target(table, request; all_if_empty=false)
    rows = selected_rows(table)
    if isempty(rows)
        if all_if_empty
            rows = collect(1:n_rows(table))
        elseif n_rows(table) > 0 && haskey(request, "row")
            rows = [_desktop_integer(request, "row"; min=1, max=n_rows(table))]
        end
    end
    return rows
end

function _desktop_row_menu(request)
    table = _desktop_current_table(request)
    action = _desktop_string(request, "action")
    n = n_rows(table)
    before = copy(table.row_states)
    focus_row = nothing
    data_changed = false
    model_changed = false
    result = Dict{String,Any}("action"=>action, "table_generation"=>_DESKTOP_TABLE_GENERATION[])
    if action in ("select_all", "clear_select", "invert_select")
        action == "select_all" ? set_selected!(table, collect(1:n)) :
            action == "clear_select" ? clear_selection!(table) : invert_selection!(table)
    elseif action in ("hide_exclude", "toggle_exclude", "toggle_hide", "toggle_label")
        rows = _desktop_row_menu_target(table, request; all_if_empty=true)
        if action == "hide_exclude"
            table.row_states.hidden[rows] .= true
            table.row_states.excluded[rows] .= true
        else
            field = action == "toggle_exclude" ? :excluded : action == "toggle_hide" ? :hidden : :labeled
            states = getfield(table.row_states, field)
            states[rows] .= !all(states[rows])
        end
    elseif action in ("select_excluded", "select_hidden", "select_labeled")
        field = action == "select_excluded" ? :excluded : action == "select_hidden" ? :hidden : :labeled
        table.row_states.selected = copy(getfield(table.row_states, field))
    elseif action in ("clear_states", "clear_selected_states")
        rows = action == "clear_states" ? collect(1:n) : selected_rows(table)
        # Selection is an interaction state: retain it so subsequent row actions
        # still target the same rows after their persistent states are cleared.
        for field in (:excluded, :hidden, :labeled, :color, :marker)
            getfield(table.row_states, field)[rows] .= 0
        end
    elseif action in ("color", "marker")
        value = _desktop_integer(request, "value"; max=255)
        rows = _desktop_row_menu_target(table, request; all_if_empty=true)
        getfield(table.row_states, Symbol(action))[rows] .= UInt8(value)
    elseif action in ("goto", "next_selected", "previous_selected")
        n > 0 || throw(ArgumentError("The table has no rows."))
        row = _desktop_integer(request, "row"; default=1, min=1, max=n)
        if action == "goto"
            focus_row = row
        else
            rows = selected_rows(table)
            isempty(rows) && throw(ArgumentError("Select rows before navigating the selection."))
            candidates = filter(r -> action == "next_selected" ? r > row : r < row, rows)
            focus_row = action == "next_selected" ? (isempty(candidates) ? first(rows) : first(candidates)) :
                (isempty(candidates) ? last(rows) : last(candidates))
        end
        _DESKTOP_OFFSET[] = div(focus_row-1, max(1, _DESKTOP_LIMIT[])) * max(1, _DESKTOP_LIMIT[])
    elseif action == "random"
        amount = _desktop_integer(request, "count"; min=0, max=n)
        seed = _desktop_integer(request, "seed"; default=0, max=Int(typemax(Int32)))
        rng = JDoEData.Random.MersenneTwister(seed)
        set_selected!(table, sort!(JDoEData.Random.randperm(rng, n)[1:amount]))
    elseif action in ("matching", "matching_any")
        source = _desktop_row_menu_target(table, request)
        isempty(source) && throw(ArgumentError("Select a cell or row to match."))
        cols = _desktop_row_menu_columns(table, request)
        if action == "matching"
            keys = Set(Tuple(c.data[r] for c in cols) for r in source)
            rows = [r for r in 1:n if Tuple(c.data[r] for c in cols) in keys]
        else
            # All Matching Cells uses the selected source values in every column.
            keys = Set(c.data[r] for c in cols for r in source)
            rows = [r for r in 1:n if any(c -> c.data[r] in keys, table.columns)]
        end
        set_selected!(table, rows)
    elseif action == "duplicates"
        cols = _desktop_row_menu_columns(table, request)
        include_first = _desktop_boolean(request, "include_first"; default=false)
        groups = Dict{Any,Vector{Int}}()
        for r in 1:n
            push!(get!(groups, Tuple(c.data[r] for c in cols), Int[]), r)
        end
        rows = Int[]
        for group in Base.values(groups)
            length(group) > 1 && append!(rows, include_first ? group : group[2:end])
        end
        set_selected!(table, sort!(rows))
    elseif action == "dominant"
        cols = _desktop_row_menu_columns(table, request; numeric=true)
        directions = get(request, "directions", String[])
        directions isa AbstractVector && all(d -> d isa AbstractString, directions) ||
            throw(ArgumentError("Invalid dominant selection directions."))
        isempty(directions) && (directions = fill("max", length(cols)))
        length(directions) == length(cols) && all(d -> d in ("min", "max"), directions) ||
            throw(ArgumentError("Choose minimize or maximize for each column."))
        valid = [r for r in 1:n if all(c -> !ismissing(c.data[r]) && isfinite(c.data[r]), cols)]
        length(valid)^2 * length(cols) <= 100_000_000 ||
            throw(ArgumentError("Dominant selection supports at most 100 million comparisons. Use fewer rows or columns."))
        rows = Int[]
        for r in valid
            dominated = any(valid) do candidate
                candidate == r && return false
                weak = all(zip(cols, directions)) do pair
                    c, direction = pair
                    direction == "max" ? c.data[candidate] >= c.data[r] : c.data[candidate] <= c.data[r]
                end
                weak && any(c -> c.data[candidate] != c.data[r], cols)
            end
            dominated || push!(rows, r)
        end
        set_selected!(table, rows)
    elseif action == "color_by_column"
        col = column(table, _desktop_string(request, "column"))
        assign_color = _desktop_boolean(request, "color"; default=true)
        assign_marker = _desktop_boolean(request, "marker"; default=false)
        assign_color || assign_marker || throw(ArgumentError("Choose colors, markers, or both."))
        levels = Dict{Any,Int}()
        ids = [get!(levels, value, length(levels)+1) for value in col.data]
        assign_color && (table.row_states.color .= UInt8.(mod1.(ids, 12)))
        assign_marker && (table.row_states.marker .= UInt8.(mod1.(ids, 8)))
        result["levels"] = length(levels)
    elseif action == "name_selection"
        name = _desktop_string(request, "name")
        selected_label = _desktop_string(request, "selected_label"; default="Selected", empty=true)
        unselected_label = _desktop_string(request, "unselected_label"; default="", empty=true)
        has_column(table, name) && throw(ArgumentError("Column '$name' already exists. Choose a new name."))
        values = [flag ? selected_label : unselected_label for flag in table.row_states.selected]
        staged = deepcopy(table)
        add_column!(staged, Column(name, values; data_type=:Character, modeling_type=:Nominal))
        table.columns = staged.columns
        data_changed = model_changed = true
    elseif action == "move"
        rows = _desktop_row_menu_target(table, request)
        isempty(rows) && throw(ArgumentError("Select rows to move."))
        where = _desktop_string(request, "where"; default="start")
        where in ("start", "end", "after") || throw(ArgumentError("Invalid move destination."))
        destination = where == "after" ? _desktop_integer(request, "after"; min=1, max=n) : Symbol(where)
        staged = deepcopy(table)
        statement = move_rows!(staged, rows; to=destination)
        refresh_formulas!(staged)
        table.columns = staged.columns
        table.row_states = staged.row_states
        record!(SESSION[], statement)
        data_changed = model_changed = true
        focus_row = where == "start" ? 1 : where == "end" ? n-length(rows)+1 :
            count(r -> r <= destination && !(r in rows), 1:n)+1
        _DESKTOP_OFFSET[] = div(focus_row-1, max(1, _DESKTOP_LIMIT[])) * max(1, _DESKTOP_LIMIT[])
    else
        throw(ArgumentError("Unknown row menu action '$action'."))
    end
    changed = data_changed || table.row_states != before
    model_changed |= table.row_states.excluded != before.excluded
    model_changed && _desktop_clear_report!()
    result["changed"] = changed
    result["persistent_changed"] = data_changed || any(f -> getfield(before, f) != getfield(table.row_states, f),
        (:excluded, :hidden, :labeled, :color, :marker))
    result["model_changed"] = model_changed
    result["selected_count"] = count(table.row_states.selected)
    result["changed_count"] = n == length(table.row_states) ? count(i -> any(f -> getfield(before, f)[i] != getfield(table.row_states, f)[i], fieldnames(RowStates)), 1:n) : n
    focus_row === nothing || (result["focus_row"] = focus_row)
    return result
end
