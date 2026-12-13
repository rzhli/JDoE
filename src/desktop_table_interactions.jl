# Read-only table views and transactional row editing. View row numbers always
# refer to the source table; viewing a subset never changes analysis row states.
function _desktop_current_table(request)
    table = require_table(SESSION[])
    generation = _desktop_integer(request, "table_generation"; max=typemax(Int))
    table === _DESKTOP_TABLE_IDENTITY[] && generation == _DESKTOP_TABLE_GENERATION[] ||
        throw(ArgumentError("The data table has changed. Reopen this view."))
    return table
end

_desktop_level_key(value) = ismissing(value) ? "m:" : "v:" * string(value)

function _desktop_table_filter(request, save::Bool=false)
    table = _desktop_current_table(request)
    terms = get(request, "terms", Any[])
    terms isa AbstractVector && length(terms) <= 64 || throw(ArgumentError("Invalid table filters."))
    join = _desktop_string(request, "join"; default="and")
    join in ("and", "or") || throw(ArgumentError("Invalid filter combination."))
    invert = _desktop_boolean(request, "invert"; default=false)
    mask = join == "and" ? trues(n_rows(table)) : falses(n_rows(table))
    active = false
    groups = Any[]
    normalized = Any[]
    seen = Set{String}()
    for term in terms
        term isa AbstractDict || throw(ArgumentError("Invalid column filter."))
        name = _desktop_string(term, "column")
        name in seen && throw(ArgumentError("Duplicate filter column '$name'."))
        push!(seen, name)
        col = column(table, name)
        values = _desktop_names(term, "values"; default=String[])
        all(v -> v == "m:" || startswith(v, "v:"), values) || throw(ArgumentError("Invalid filter values."))
        search = lowercase(_desktop_string(term, "search"; default="", empty=true))
        row_keys = _desktop_level_key.(col.data)
        if !isempty(values)
            active = true
            selected = Set(values)
            matched = map(k -> k in selected, row_keys)
            join == "and" ? (mask .&= matched) : (mask .|= matched)
        end
        counts = Dict{String,Int}()
        for key in row_keys
            counts[key] = get(counts, key, 0) + 1
        end
        ordered = sort!(collect(keys(counts)))
        # Keep missing and the literal empty string distinct.
        candidates = filter(k -> k in values || occursin(search, lowercase(k == "m:" ? "Missing 缺失" : k[3:end])), ordered)
        shown = candidates[1:min(end, 1000)]
        push!(groups, Dict("column"=>name, "count"=>length(ordered), "truncated"=>length(candidates)>1000,
            "levels"=>[Dict("key"=>k, "label"=>k == "m:" ? "" : k[3:end], "missing"=>k == "m:", "count"=>counts[k]) for k in shown]))
        push!(normalized, Dict("column"=>name, "values"=>values))
    end
    active || (mask .= true)
    active && invert && (mask .= .!mask)
    if save
        name = _desktop_string(request, "name")
        views = deepcopy(get(table.metadata, "desktop_filter_views", Any[]))
        filter!(v -> get(v, "name", "") != name, views)
        push!(views, Dict("name"=>name, "terms"=>normalized, "join"=>join, "invert"=>invert))
        table.metadata["desktop_filter_views"] = views
    end
    ids = findall(mask)
    limit = _desktop_integer(request, "limit"; default=100, min=1, max=500)
    offset = _desktop_integer(request, "offset"; default=0)
    offset = min(offset, max(0, div(length(ids)-1, limit)*limit))
    visible = ids[offset+1:min(end, offset+limit)]
    return Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "groups"=>groups, "row_ids"=>visible,
        "page"=>Dict("offset"=>offset, "limit"=>limit, "total"=>length(ids),
            "rows"=>[String[ismissing(c.data[r]) ? "" : string(c.data[r]) for c in table.columns] for r in visible],
            "states"=>[_row_state_letters(table.row_states, r) for r in visible],
            "colors"=>Int.(table.row_states.color[visible]),
            "markers"=>Int.(table.row_states.marker[visible])), "saved"=>save)
end

function _desktop_row_editor(request)
    table = _desktop_current_table(request)
    row = _desktop_integer(request, "row"; min=1, max=n_rows(table))
    action = _desktop_string(request, "action"; default="read")
    action in ("read", "save", "add") || throw(ArgumentError("Invalid row editor action."))
    changes = get(request, "changes", Any[])
    changes isa AbstractVector || throw(ArgumentError("Invalid row changes."))
    target = _desktop_integer(request, "target"; default=row, min=1, max=n_rows(table))
    changed = false
    if action != "read"
        staged = deepcopy(table)
        statements = String[]
        seen = Set{String}()
        for change in changes
            name = _desktop_string(change, "column")
            name in seen && throw(ArgumentError("Duplicate row edit '$name'."))
            push!(seen, name)
            col = column(staged, name)
            has_property(col, Formula) && throw(ArgumentError("Formula column '$name' is read-only."))
            before = _desktop_string(change, "before"; empty=true)
            old = ismissing(col.data[row]) ? "" : string(col.data[row])
            old == before || throw(ArgumentError("'$name' changed while editing. Reopen the row editor."))
            value = parse_cell_value(col, _desktop_string(change, "value"; empty=true))
            isequal(value, col.data[row]) && continue
            col.data[row] = value
            literal = ismissing(value) ? "." : value isa AbstractString ? script_string(value) : string(value)
            push!(statements, _colref_text(name) * "[$row] = " * literal * ";")
        end
        if action == "add"
            push!(statements, add_rows!(staged, 1))
            target = n_rows(staged)
        end
        changed = !isempty(statements)
        if changed
            refresh_formulas!(staged)
            table.columns = staged.columns
            table.row_states = staged.row_states
            foreach(statement -> record!(SESSION[], statement), statements)
            _desktop_clear_report!()
        end
    elseif !isempty(changes)
        throw(ArgumentError("Read requests cannot contain edits."))
    end
    return Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "row"=>target, "total"=>n_rows(table),
        "cells"=>String[ismissing(c.data[target]) ? "" : string(c.data[target]) for c in table.columns],
        "selected_rows"=>findall(table.row_states.selected), "changed"=>changed)
end
