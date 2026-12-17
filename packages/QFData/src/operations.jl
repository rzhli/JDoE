# ---------------------------------------------------------------------------
# Table operations (spec v2, scope A)
#
# Two families, mirroring the reference implementation:
#   * row-state operations mutate `dt.row_states` and return the statement
#     that performed them — they never create a table;
#   * table-producing operations return a NEW DataTable carrying a
#     `TableScript("Source", …)` with the complete generating statement.
# Script spellings marked Observed come from reference samples; the rest are
# Inferred from the dialog vocabulary and say so in their docstrings.
# ---------------------------------------------------------------------------

const _STAT_NAMES = Dict(:mean => "Mean", :std => "Std Dev", :min => "Min",
                         :max => "Max", :sum => "Sum", :median => "Median",
                         :range => "Range", :n => "N", :nmissing => "N Missing")

# Script helpers ------------------------------------------------------------

_ref(dt::DataTable) = "Data Table( " * _quote(dt.name) * " )"

# `:name` for plain names, `:"name"n` for names JSL could not read bare (Inferred).
function _colref(name)
    s = String(name)
    return occursin(r"^[A-Za-z_][A-Za-z0-9_ ]*$", s) ? ":" * s : ":" * _quote(s) * "n"
end
_cols(names) = join((_colref(n) for n in names), ", ")
_rows(idx) = "[" * join(idx, ", ") * "]"

_names(dt::DataTable, cols) = String[String(c) for c in cols]

function _check_columns(dt::DataTable, cols)
    for c in cols
        has_column(dt, String(c)) ||
            throw(ArgumentError("No column named $(c) in table $(dt.name)."))
    end
    return _names(dt, cols)
end

function _check_rows(dt::DataTable, rows::AbstractVector{<:Integer})
    n = n_rows(dt)
    for r in rows
        1 <= r <= n || throw(ArgumentError("Row $r is outside 1:$n in table $(dt.name)."))
    end
    return Int[rows...]
end
_check_rows(dt::DataTable, rows::BitVector) =
    (length(rows) == n_rows(dt) || throw(ArgumentError("Row mask length mismatch."));
     findall(rows))

# Build a derived table: data from `df`, column metadata carried over from
# `template` where names match, plus the Source script.
function _derive(df::DataFrame, name::AbstractString, script::AbstractString,
                 template::DataTable)
    isempty(strip(name)) && throw(ArgumentError("The output table name is empty."))
    out = from_dataframe(df; name = name)
    for (i, c) in enumerate(out.columns)
        has_column(template, c.name) || continue
        t = column(template, c.name)
        mt = t.data_type == c.data_type ? t.modeling_type : c.modeling_type
        out.columns[i] = Column(c.name, c.data, mt, c.data_type, copy(t.properties))
    end
    push!(out.table_scripts, TableScript("Source", script))
    out.metadata["source_table"] = template.name
    return out
end

# ---------------------------------------------------------------------------
# Row state accessors
# ---------------------------------------------------------------------------

row_states(dt::DataTable) = dt.row_states
selected_rows(dt::DataTable) = findall(dt.row_states.selected)
excluded_rows(dt::DataTable) = findall(dt.row_states.excluded)
hidden_rows(dt::DataTable) = findall(dt.row_states.hidden)
labeled_rows(dt::DataTable) = findall(dt.row_states.labeled)
n_selected(dt::DataTable) = count(dt.row_states.selected)

# ---------------------------------------------------------------------------
# Row state operations (mutate; return the statement)
# ---------------------------------------------------------------------------

"""
    select_where!(dt, pred; script) -> String

Replace the selection with the rows for which `pred(row)` is `true`. `row` is
a `DataFrameRow`, so `r -> r.age > 14` works; `missing` counts as not
selected. `script` is the predicate's script text, recorded as
`Select Where( … )` (Observed) until the formula evaluator can parse it.
"""
function select_where!(dt::DataTable, pred::Function; script::AbstractString)
    isempty(strip(script)) && throw(ArgumentError("select_where! needs the predicate's script text."))
    sel = falses(n_rows(dt))
    for (i, r) in enumerate(eachrow(_frame(dt)))
        v = pred(r)
        if v === true
            sel[i] = true
        elseif !(v === false || v === missing)
            throw(ArgumentError("The predicate must return Bool or missing (row $i returned $(repr(v)))."))
        end
    end
    dt.row_states.selected = sel
    return "$(_ref(dt)) << Select Where( $(script) );"
end

"""
    set_selected!(dt, rows) -> String

Replace the selection with `rows` (indices or a `BitVector`). Observed as a
message; argument form Inferred.
"""
function set_selected!(dt::DataTable, rows)
    idx = _check_rows(dt, rows)
    sel = falses(n_rows(dt)); sel[idx] .= true
    dt.row_states.selected = sel
    return "$(_ref(dt)) << Set Selected( $(_rows(idx)) );"
end

"""
    select_rows!(dt, rows) -> String

Add `rows` to the current selection (Observed: `Select Rows( rows )`).
"""
function select_rows!(dt::DataTable, rows)
    idx = _check_rows(dt, rows)
    dt.row_states.selected[idx] .= true
    return "$(_ref(dt)) << Select Rows( $(_rows(idx)) );"
end

"""
    invert_selection!(dt) -> String
"""
function invert_selection!(dt::DataTable)
    dt.row_states.selected = .!dt.row_states.selected
    return "$(_ref(dt)) << Invert Row Selection();"
end

"""
    clear_selection!(dt) -> String
"""
function clear_selection!(dt::DataTable)
    fill!(dt.row_states.selected, false)
    return "$(_ref(dt)) << Clear Select();"
end

"""
    exclude!(dt, rows; on = true) -> String
    hide!(dt, rows; on = true) -> String
    label!(dt, rows; on = true) -> String

Set (or clear with `on = false`) the excluded / hidden / labeled state of
`rows`. Observed as messages; the explicit row-list form is Inferred.
"""
function exclude!(dt::DataTable, rows; on::Bool = true)
    idx = _check_rows(dt, rows)
    dt.row_states.excluded[idx] .= on
    return "$(_ref(dt)) << Exclude( $(_rows(idx)), $(Int(on)) );"
end

function hide!(dt::DataTable, rows; on::Bool = true)
    idx = _check_rows(dt, rows)
    dt.row_states.hidden[idx] .= on
    return "$(_ref(dt)) << Hide( $(_rows(idx)), $(Int(on)) );"
end

function label!(dt::DataTable, rows; on::Bool = true)
    idx = _check_rows(dt, rows)
    dt.row_states.labeled[idx] .= on
    return "$(_ref(dt)) << Label( $(_rows(idx)), $(Int(on)) );"
end

# ---------------------------------------------------------------------------
# In-place table edits (mutate; return the statement)
# ---------------------------------------------------------------------------

"""
    set_name!(dt, name) -> String   (Observed: `Set Name( "…" )`)
"""
function set_name!(dt::DataTable, name::AbstractString)
    isempty(strip(name)) && throw(ArgumentError("The table name is empty."))
    old = _ref(dt)
    dt.name = String(name)
    return "$old << Set Name( $(_quote(name)) );"
end

function _rebuild_with_rows(dt::DataTable, newdata::Dict{String,<:AbstractVector})
    for i in eachindex(dt.columns)
        c = dt.columns[i]
        d = newdata[c.name]
        dt.columns[i] = Column(c.name, d, c.modeling_type, infer_data_type(d), c.properties)
    end
    return dt
end

"""
    add_rows!(dt, n::Integer) -> String
    add_rows!(dt, rows::AbstractVector{<:AbstractDict}) -> Vector{String}

Append `n` empty rows, or one row per `Dict(column => value)` (absent columns
become `missing`). Observed: `Add Rows( n )`, `Add Rows( {:a = 1, :b = 2} )`.
"""
function add_rows!(dt::DataTable, n::Integer)
    n >= 0 || throw(ArgumentError("Cannot add $n rows."))
    n_cols(dt) > 0 || throw(ArgumentError("Cannot add rows to a table with no columns."))
    newdata = Dict{String,AbstractVector}(c.name => vcat(c.data, fill(missing, n))
                                          for c in dt.columns)
    _rebuild_with_rows(dt, newdata)
    _resize!(dt.row_states, n_rows(dt))
    return "$(_ref(dt)) << Add Rows( $n );"
end

function add_rows!(dt::DataTable, rows::AbstractVector{<:AbstractDict})
    n_cols(dt) > 0 || throw(ArgumentError("Cannot add rows to a table with no columns."))
    names = Set(column_names(dt))
    for r in rows, k in keys(r)
        String(k) in names || throw(ArgumentError("Unknown column $(k) in added row."))
    end
    newdata = Dict{String,AbstractVector}()
    for c in dt.columns
        # no `Any[...]`: let vcat promote the eltype (Vector{Any} would break Arrow)
        vals = [get(r, c.name, get(r, Symbol(c.name), missing)) for r in rows]
        newdata[c.name] = vcat(c.data, vals)
    end
    _rebuild_with_rows(dt, newdata)
    _resize!(dt.row_states, n_rows(dt))
    return String["$(_ref(dt)) << Add Rows( {" *
                  join((_colref(String(k)) * " = " * _lit(v) for (k, v) in r), ", ") *
                  "} );" for r in rows]
end

_lit(x::AbstractString) = _quote(x)
_lit(x::Missing) = "."
_lit(x::Bool) = x ? "1" : "0"
_lit(x::Real) = string(x)
_lit(x) = _quote(string(x))

"""
    delete_rows!(dt, rows) -> String

Delete explicit row indices, keeping surviving data, metadata and all six row
state fields aligned. Formulas are recalculated on the shortened table before
committing, so a validation or formula failure leaves the original intact.
The explicit `Delete Rows( [indices] )` recorded statement is Inferred.
"""
function delete_rows!(dt::DataTable, rows::AbstractVector{<:Integer})
    idx = sort!(unique(_check_rows(dt, rows)))
    isempty(idx) && throw(ArgumentError("Choose at least one row to delete."))
    keep = setdiff(1:n_rows(dt), idx)
    states = copy(dt.row_states)
    _permute!(states, keep)
    staged = DataTable(dt.name;
        columns = [Column(c.name, c.data[keep], c.modeling_type, c.data_type, c.properties)
                   for c in dt.columns],
        row_states = states, table_variables = dt.table_variables,
        table_scripts = dt.table_scripts, metadata = dt.metadata)
    # No rows remain to evaluate. Keep typed empty vectors and their column
    # types, instead of the formula evaluator's untyped Any[] empty result.
    isempty(keep) || refresh_formulas!(staged)
    dt.columns = staged.columns
    dt.row_states = staged.row_states
    return "$(_ref(dt)) << Delete Rows( $(_rows(idx)) );"
end

"""
    move_rows!(dt, rows; to = :start) -> String

Move `rows` to `:start`, `:end`, or after row `k` (`to = k`). Observed:
`Move Rows( At Start )`; explicit row list Inferred.
"""
function move_rows!(dt::DataTable, rows; to = :start)
    idx = sort!(unique(_check_rows(dt, rows)))
    n = n_rows(dt)
    rest = setdiff(1:n, idx)
    perm, where = if to === :start
        vcat(idx, rest), "At Start"
    elseif to === :end
        vcat(rest, idx), "At End"
    elseif to isa Integer
        1 <= to <= n || throw(ArgumentError("Cannot move after row $to; table has $n rows."))
        k = count(r -> r <= to, rest)
        vcat(rest[1:k], idx, rest[k+1:end]), "After( $to )"
    else
        throw(ArgumentError("`to` must be :start, :end or a row number."))
    end
    newdata = Dict{String,AbstractVector}(c.name => c.data[perm] for c in dt.columns)
    _rebuild_with_rows(dt, newdata)
    _permute!(dt.row_states, perm)
    return "$(_ref(dt)) << Move Rows( $(_rows(idx)), $where );"
end

"""
    rename_column!(dt, old, new) -> String

Rename a column in place — the grid's double-click on a column title, the
column header's `Set Name`. Observed message form (`:col << Set Name( "…" )`);
the double-click path is Inferred. The column keeps its data, modeling type and
properties. Formulas and value-order properties that name the old column are
left untouched (Inferred).
"""
function rename_column!(dt::DataTable, old, new)
    oldname, newname = String(old), String(new)
    isempty(strip(newname)) && throw(ArgumentError("The new column name is empty."))
    has_column(dt, oldname) ||
        throw(ArgumentError("No column named $oldname in table $(dt.name)."))
    newname != oldname && has_column(dt, newname) &&
        throw(ArgumentError("A column named $newname already exists in table $(dt.name)."))
    i = findfirst(c -> c.name == oldname, dt.columns)
    c = dt.columns[i]
    dt.columns[i] = Column(newname, c.data, c.modeling_type, c.data_type, c.properties)
    return "$(_colref(oldname)) << Set Name( $(_quote(newname)) );"
end

"""
    sort_rows!(dt, by; descending = false) -> String

Sort the table in place by one or more columns (`by` a column name or a vector
of names). The sort is stable; `missing` sorts last ascending (first
descending); the column data and the row states are permuted together.
Recorded as `Sort( By( :col ), Order( Ascending ), Replace Table )` (Inferred
from the observed `Sort by Column…` / `Sort Ascending` vocabulary).
"""
function sort_rows!(dt::DataTable, by; descending::Bool = false)
    names = by isa AbstractVector || by isa Tuple ? String[String(c) for c in by] :
            [String(by)]
    isempty(names) && throw(ArgumentError("sort_rows! needs at least one column."))
    cols = _check_columns(dt, names)
    n = n_rows(dt)
    if n > 1
        df = _frame(dt)
        perm = sortperm(collect(1:n);
                        lt = (i, j) -> _row_less(df, cols, i, j, descending))
        newdata = Dict{String,AbstractVector}(c.name => c.data[perm] for c in dt.columns)
        _rebuild_with_rows(dt, newdata)
        _permute!(dt.row_states, perm)
    end
    return _sort_statement(dt, names, descending)
end

_sort_statement(dt::DataTable, names, descending::Bool) =
    "$(_ref(dt)) << Sort( By( $(_cols(names)) ), Order( " *
    (descending ? "Descending" : "Ascending") * " ), Replace Table );"

# Row comparison for `sort_rows!`: column by column, `missing` last ascending,
# equal rows keep their order (the sort is stable).
function _row_less(df, cols, i::Integer, j::Integer, descending::Bool)
    for c in cols
        a, b = df[i, c], df[j, c]
        if a === missing || b === missing
            a === missing && b === missing && continue
            return a === missing ? false : true
        end
        a == b && continue
        return descending ? isless(b, a) : isless(a, b)
    end
    return false
end

# ---------------------------------------------------------------------------
# Table-producing operations (return a new DataTable with a Source script)
# ---------------------------------------------------------------------------

"""
    subset_table(dt; rows = :selected, columns = nothing, name = nothing,
                 invisible = false) -> DataTable

New table from `rows` (`:selected` — the current selection, or every row when
nothing is selected; `:all`; indices; a `BitVector`) and `columns` (`nothing`
= all). Observed forms: `Subset( Columns( :a ), Output Table Name( "…" ) )`
and bare `Subset( Columns, Rows, OutputTableName( "…" ), invisible )`.
`All Rows` for `rows = :all` is Inferred from the dialog.
"""
function subset_table(dt::DataTable; rows = :selected, columns = nothing,
                      name = nothing, invisible::Bool = false)
    n = n_rows(dt)
    idx, rows_part = if rows === :selected
        s = selected_rows(dt)
        (isempty(s) ? collect(1:n) : s), ""
    elseif rows === :all
        collect(1:n), "All Rows"
    else
        r = _check_rows(dt, rows)
        r, "Rows( $(_rows(r)) )"
    end
    cols = columns === nothing ? column_names(dt) : _check_columns(dt, columns)
    cols_part = columns === nothing ? "" : "Columns( $(_cols(cols)) )"
    outname = name === nothing ? "Subset of $(dt.name)" : String(name)

    parts = filter(!isempty, [cols_part, rows_part,
                              "Output Table Name( $(_quote(outname)) )",
                              invisible ? "Invisible" : ""])
    script = "$(_ref(dt)) << Subset( $(join(parts, ", ")) );"
    df = _frame(dt)[idx, cols]
    return _derive(df, outname, script, dt)
end

"""
    concatenate(dts...; name = nothing) -> DataTable

Rows of all tables, columns matched by name (`missing` where absent).
Observed: `Concatenate( Data Table( "B" ) )`.
"""
function concatenate(dts::DataTable...; name = nothing)
    length(dts) >= 2 || throw(ArgumentError("concatenate needs at least two tables."))
    first = dts[1]
    outname = name === nothing ? "$(first.name) Concatenated" : String(name)
    df = vcat((_frame(d) for d in dts)...; cols = :union)
    others = join((_ref(d) for d in dts[2:end]), ", ")
    script = "$(_ref(first)) << Concatenate( $others, Output Table( $(_quote(outname)) ) );"
    return _derive(df, outname, script, first)
end

"""
    concatenate!(dt, others...) -> String

Append the rows of `others` to `dt` in place — the dialog's
"Append to first table" (Observed). New columns are added as needed; appended
rows get default row state.
"""
function concatenate!(dt::DataTable, others::DataTable...)
    isempty(others) && throw(ArgumentError("concatenate! needs at least one other table."))
    df = vcat(_frame(dt), (_frame(d) for d in others)...; cols = :union)
    existing = Dict(c.name => c for c in dt.columns)
    newcols = Column[]
    for nm in names(df)
        d = df[!, nm]
        if haskey(existing, nm)
            c = existing[nm]
            push!(newcols, Column(nm, d, c.modeling_type, infer_data_type(d), c.properties))
        else
            push!(newcols, Column(nm, d))
        end
    end
    dt.columns = newcols
    _resize!(dt.row_states, n_rows(dt))
    others_ref = join((_ref(d) for d in others), ", ")
    return "$(_ref(dt)) << Concatenate( $others_ref, \"Append to first table\" );"
end

"""
    stack_table(dt, columns; source_label = "Label", stacked_data = "Data",
                drop_other_columns = true, name = nothing) -> DataTable

Wide → long (Observed grammar).
"""
function stack_table(dt::DataTable, columns; source_label::AbstractString = "Label",
                     stacked_data::AbstractString = "Data",
                     drop_other_columns::Bool = true, name = nothing)
    cols = _check_columns(dt, columns)
    isempty(cols) && throw(ArgumentError("stack_table needs at least one column."))
    outname = name === nothing ? "$(dt.name) Stacked" : String(name)
    df = DataFrames.stack(_frame(dt), cols;
                          variable_name = String(source_label),
                          value_name = String(stacked_data), variable_eltype = String)
    drop_other_columns && (df = df[:, [String(source_label), String(stacked_data)]])
    script = "$(_ref(dt)) << Stack( columns( $(_cols(cols)) ), " *
             "Source Label Column( $(_quote(source_label)) ), " *
             "Stacked Data Column( $(_quote(stacked_data)) ), " *
             "Output Table( $(_quote(outname)) ), " *
             "Drop All Other Columns( $(Int(drop_other_columns)) ) );"
    return _derive(df, outname, script, dt)
end

"""
    split_table(dt; split_by, split, group = nothing, remaining = :drop_all,
                name = nothing) -> DataTable

Long → wide: one new column per value of `split_by`, holding `split`, one row
per `group` (or per combination of all other columns when `group` is
`nothing`). `remaining = :keep_all` keeps the other columns as row keys.
Duplicate (group, split_by) pairs raise `ArgumentError`. Observed grammar.
"""
function split_table(dt::DataTable; split_by, split, group = nothing,
                     remaining::Symbol = :drop_all, name = nothing)
    remaining in (:drop_all, :keep_all) ||
        throw(ArgumentError("remaining must be :drop_all or :keep_all."))
    sb = only(_check_columns(dt, [split_by]))
    sv = only(_check_columns(dt, [split]))
    g = group === nothing ? String[] : _check_columns(dt, group isa AbstractVector ? group : [group])
    outname = name === nothing ? "$(dt.name) Split by $sb" : String(name)
    df = _frame(dt)
    wide = if remaining === :keep_all || isempty(g)
        isempty(g) ? DataFrames.unstack(df, sb, sv) :
                     DataFrames.unstack(df, vcat(g, setdiff(names(df), [g; sb; sv])), sb, sv)
    else
        DataFrames.unstack(df[:, vcat(g, [sb, sv])], g, sb, sv)
    end
    parts = ["Split By( $(_colref(sb)) )", "Split( $(_colref(sv)) )"]
    isempty(g) || push!(parts, "Group( $(_cols(g)) )")
    push!(parts, "Remaining Columns( $(remaining === :drop_all ? "Drop All" : "Keep All") )")
    push!(parts, "Output Table( $(_quote(outname)) )")
    script = "$(_ref(dt)) << Split( $(join(parts, ", ")) );"
    return _derive(wide, outname, script, dt)
end

"""
    transpose_table(dt, columns; by = nothing, label = nothing, name = nothing)
        -> DataTable

Rows ↔ columns for `columns`. `label` names the column whose values become
the new column names (otherwise `Row 1`, `Row 2`, …); the old column names
land in a `Label` column. `by` transposes within each group. Observed grammar.
"""
function transpose_table(dt::DataTable, columns; by = nothing, label = nothing,
                         name = nothing)
    cols = _check_columns(dt, columns)
    isempty(cols) && throw(ArgumentError("transpose_table needs at least one column."))
    outname = name === nothing ? "Transpose of $(dt.name)" : String(name)
    df = _frame(dt)
    bycols = by === nothing ? String[] : _check_columns(dt, by isa AbstractVector ? by : [by])
    labelcol = label === nothing ? nothing : only(_check_columns(dt, [label]))

    function _transpose_block(sub::AbstractDataFrame)
        lab = labelcol === nothing ? ["Row $i" for i in 1:nrow(sub)] :
                                     string.(sub[!, labelcol])
        allunique(lab) || throw(ArgumentError("Label values must be unique within a group."))
        t = DataFrame("Label" => cols)
        for (j, l) in enumerate(lab)
            t[!, l] = [sub[j, c] for c in cols]
        end
        return t
    end
    out = if isempty(bycols)
        _transpose_block(df)
    else
        pieces = DataFrame[]
        for g in groupby(df, bycols; sort = true)
            t = _transpose_block(g)
            for b in reverse(bycols)
                insertcols!(t, 1, b => fill(first(g[!, b]), nrow(t)))
            end
            push!(pieces, t)
        end
        vcat(pieces...; cols = :union)
    end
    parts = ["columns( $(_cols(cols)) )"]
    isempty(bycols) || push!(parts, "By( $(_cols(bycols)) )")
    labelcol === nothing || push!(parts, "Label( $(_colref(labelcol)) )")
    push!(parts, "Output Table( $(_quote(outname)) )")
    script = "$(_ref(dt)) << Transpose( $(join(parts, ", ")) );"
    return _derive(out, outname, script, dt)
end

"""
    join_tables(a, b; kind = :matching, on = nothing,
                drop_multiples = (false, false), include_nonmatches = (false, false),
                preserve_order = true, name = nothing) -> DataTable

* `:matching` — on `on` (`:id` or `:id => :other_id`, or a vector of them);
  `include_nonmatches = (left, right)` picks inner/left/right/outer;
  `drop_multiples = (left, right)` de-duplicates keys per side first.
* `:cartesian` — every pair of rows.
* `:by_row_number` — side by side, padded with `missing`.
Same-named non-key columns from `b` get a `_1` suffix. All three modes
Observed.
"""
function join_tables(a::DataTable, b::DataTable; kind::Symbol = :matching, on = nothing,
                     drop_multiples::Tuple{Bool,Bool} = (false, false),
                     include_nonmatches::Tuple{Bool,Bool} = (false, false),
                     preserve_order::Bool = true, name = nothing)
    outname = name === nothing ? "$(a.name) Join $(b.name)" : String(name)
    fa, fb = _frame(a), _frame(b)
    df, mode = if kind === :matching
        on === nothing && throw(ArgumentError("join_tables(kind = :matching) needs `on`."))
        pairs = [p isa Pair ? String(p.first) => String(p.second) : String(p) => String(p)
                 for p in (on isa AbstractVector ? on : [on])]
        for (l, r) in pairs
            has_column(a, l) || throw(ArgumentError("No column $l in $(a.name)."))
            has_column(b, r) || throw(ArgumentError("No column $r in $(b.name)."))
        end
        drop_multiples[1] && (fa = unique(fa, first.(pairs)))
        drop_multiples[2] && (fb = unique(fb, last.(pairs)))
        ord = preserve_order ? :left : :undefined
        f = include_nonmatches == (false, false) ? innerjoin :
            include_nonmatches == (true, false)  ? leftjoin :
            include_nonmatches == (false, true)  ? rightjoin : outerjoin
        joined = f(fa, fb; on = [Symbol(l) => Symbol(r) for (l, r) in pairs],
                  makeunique = true, order = ord)
        joined, "By Matching Columns( $(join((_colref(l) * " = " * _colref(r) for (l, r) in pairs), ", ")) ), " *
                "Drop multiples( $(Int(drop_multiples[1])), $(Int(drop_multiples[2])) ), " *
                "\"Include non-matches\"n( $(Int(include_nonmatches[1])), $(Int(include_nonmatches[2])) ), " *
                "Preserve main table order( $(Int(preserve_order)) )"
    elseif kind === :cartesian
        crossjoin(fa, fb; makeunique = true), "Cartesian Join"
    elseif kind === :by_row_number
        n = max(nrow(fa), nrow(fb))
        pad(f) = nrow(f) == n ? f : vcat(f, DataFrame([c => fill(missing, n - nrow(f))
                                                      for c in names(f)]...); cols = :union)
        hcat(pad(fa), pad(fb); makeunique = true), "By Row Number"
    else
        throw(ArgumentError("kind must be :matching, :cartesian or :by_row_number."))
    end
    script = "$(_ref(a)) << Join( With( $(_ref(b)) ), $mode, Output Table( $(_quote(outname)) ) );"
    return _derive(df, outname, script, a)
end

"""
    summarize(dt; group = nothing, stats = Pair{Symbol,Symbol}[], name = nothing)
        -> DataTable

Grouped statistics: always `N Rows`, then one column per `stat => column`
(`:mean, :std, :min, :max, :sum, :median, :range, :n, :nmissing`), named
`Mean(y)` etc. Missing values are skipped. Observed:
`Summary( Group( :g ), Mean( :y ), Output Table Name( "…" ) )`.
"""
function summarize(dt::DataTable; group = nothing,
                   stats::AbstractVector{<:Pair} = Pair{Symbol,Symbol}[], name = nothing)
    g = group === nothing ? String[] : _check_columns(dt, group isa AbstractVector ? group : [group])
    specs = [(Symbol(s.first), only(_check_columns(dt, [s.second]))) for s in stats]
    for (s, _) in specs
        haskey(_STAT_NAMES, s) ||
            throw(ArgumentError("Unknown statistic :$s; expected one of $(sort(collect(keys(_STAT_NAMES))))."))
    end
    outname = name === nothing ?
        (isempty(g) ? "$(dt.name) Summary" : "$(dt.name) By ($(join(g, ", ")))") : String(name)
    df = _frame(dt)
    ops = Any[nrow => "N Rows"]
    for (s, c) in specs
        push!(ops, c => (v -> _stat(s, v)) => "$(_STAT_NAMES[s])($c)")
    end
    out = isempty(g) ? combine(df, ops...) : combine(groupby(df, g; sort = true), ops...)
    parts = String[]
    isempty(g) || push!(parts, "Group( $(_cols(g)) )")
    for (s, c) in specs
        push!(parts, "$(_STAT_NAMES[s])( $(_colref(c)) )")
    end
    push!(parts, "Output Table Name( $(_quote(outname)) )")
    script = "$(_ref(dt)) << Summary( $(join(parts, ", ")) );"
    return _derive(out, outname, script, dt)
end

function _stat(s::Symbol, v)
    s === :nmissing && return count(ismissing, v)
    vals = collect(skipmissing(v))
    s === :n && return length(vals)
    isempty(vals) && return missing
    s === :mean   && return mean(vals)
    s === :std    && return length(vals) > 1 ? std(vals) : missing
    s === :min    && return minimum(vals)
    s === :max    && return maximum(vals)
    s === :sum    && return sum(vals)
    s === :median && return median(vals)
    s === :range  && return maximum(vals) - minimum(vals)
    throw(ArgumentError("Unknown statistic :$s."))
end

"""
    missing_data_pattern(dt, columns; name = nothing) -> DataTable

One row per distinct missing-value pattern over `columns`: `Count`,
`Number of columns missing`, `Patterns` (a 0/1 string) and a 0/1 indicator
column per input column. Observed: `Missing Data Pattern( Columns( … ) )`.
"""
function missing_data_pattern(dt::DataTable, columns; name = nothing)
    cols = _check_columns(dt, columns)
    isempty(cols) && throw(ArgumentError("missing_data_pattern needs at least one column."))
    outname = name === nothing ? "Missing Data Pattern of $(dt.name)" : String(name)
    n = n_rows(dt)
    pats = [join((ismissing(dt[c][i]) ? '1' : '0' for c in cols)) for i in 1:n]
    order = unique(pats)
    counts = Dict(p => count(==(p), pats) for p in order)
    out = DataFrame("Count" => [counts[p] for p in order],
                    "Number of columns missing" => [count(==('1'), p) for p in order],
                    "Patterns" => order)
    for (j, c) in enumerate(cols)
        out[!, c] = [p[j] == '1' ? 1 : 0 for p in order]
    end
    script = "$(_ref(dt)) << Missing Data Pattern( Columns( $(_cols(cols)) ), " *
             "Output Table( $(_quote(outname)) ) );"
    derived = _derive(out, outname, script, dt)
    # indicator columns are 0/1 counts, not the source columns' metadata
    for (i, c) in enumerate(derived.columns)
        c.name in cols && (derived.columns[i] = Column(c.name, c.data))
    end
    return derived
end

"""
    update_table!(main, with; on = nothing, ignore_missing = true) -> String

Update `main` in place from `with`, matching by `on` column pairs (or by row
number when `on === nothing`). Adds new columns present in `with`; skips
missing source values when `ignore_missing = true`.
"""
function update_table!(main::DataTable, with::DataTable; on = nothing, ignore_missing::Bool = true)
    n_main = n_rows(main)
    n_with = n_rows(with)
    pairs = if on === nothing || (on isa AbstractVector && isempty(on))
        Pair{String,String}[]
    else
        [p isa Pair ? String(p.first) => String(p.second) : String(p) => String(p)
         for p in (on isa AbstractVector ? on : [on])]
    end
    for (l, r) in pairs
        has_column(main, l) || throw(ArgumentError("No column $l in $(main.name)."))
        has_column(with, r) || throw(ArgumentError("No column $r in $(with.name)."))
    end
    right_keys = Set(last.(pairs))
    row_map = Vector{Int}(undef, n_main)
    if isempty(pairs)
        for i in 1:n_main
            row_map[i] = i <= n_with ? i : 0
        end
    else
        lookup = Dict{Tuple,Int}()
        for j in 1:n_with
            key = Tuple(column(with, r).data[j] for (_, r) in pairs)
            haskey(lookup, key) || (lookup[key] = j)
        end
        for i in 1:n_main
            key = Tuple(column(main, l).data[i] for (l, _) in pairs)
            row_map[i] = get(lookup, key, 0)
        end
    end
    for wc in with.columns
        wc.name in right_keys && continue
        if has_column(main, wc.name)
            idx = findfirst(c -> c.name == wc.name, main.columns)
            mc = main.columns[idx]
            merged = Vector{Any}(undef, n_main)
            for i in 1:n_main
                j = row_map[i]
                if j > 0 && (!ignore_missing || !ismissing(wc.data[j]))
                    merged[i] = wc.data[j]
                else
                    merged[i] = mc.data[i]
                end
            end
            # Narrow element type cleanly for Arrow compatibility
            T = promote_type(eltype(mc.data), eltype(wc.data))
            typed = Vector{T}(merged)
            main.columns[idx] = Column(mc.name, typed, mc.modeling_type, infer_data_type(typed), mc.properties)
        else
            vals = Vector{Union{Missing, nonmissingtype(eltype(wc.data))}}(missing, n_main)
            for i in 1:n_main
                j = row_map[i]
                j > 0 && (vals[i] = wc.data[j])
            end
            add_column!(main, Column(wc.name, vals; data_type = wc.data_type, modeling_type = wc.modeling_type))
        end
    end
    match_part = isempty(pairs) ? "" :
        ", By Matching Columns( " * join((_colref(l) * " = " * _colref(r) for (l, r) in pairs), ", ") * " )"
    return "$(_ref(main)) << Update( With( $(_ref(with)) )$(match_part), Ignore Missing( $(Int(ignore_missing)) ) );"
end

"""
    compare_tables(a, b; name = nothing) -> DataTable

Compare schema and cell-by-cell values of two tables, returning a derived
summary/differences table (`Row`, `Column`, `Left Value`, `Right Value`, `Status`).
"""
function compare_tables(a::DataTable, b::DataTable; name = nothing)
    outname = name === nothing ? "Compare $(a.name) with $(b.name)" : String(name)
    rows_out = Int[]
    cols_out = String[]
    left_out = String[]
    right_out = String[]
    status_out = String[]
    names_a = column_names(a); names_b = column_names(b)
    set_a = Set(names_a); set_b = Set(names_b)
    for c in names_a
        c in set_b && continue
        push!(rows_out, 0); push!(cols_out, c); push!(left_out, "Present"); push!(right_out, "(Absent)"); push!(status_out, "Only in Main")
    end
    for c in names_b
        c in set_a && continue
        push!(rows_out, 0); push!(cols_out, c); push!(left_out, "(Absent)"); push!(right_out, "Present"); push!(status_out, "Only in With")
    end
    shared = [c for c in names_a if c in set_b]
    n_max = max(n_rows(a), n_rows(b))
    for i in 1:n_max
        for c in shared
            va = i <= n_rows(a) ? column(a, c).data[i] : missing
            vb = i <= n_rows(b) ? column(b, c).data[i] : missing
            same = (ismissing(va) && ismissing(vb)) ||
                   (!ismissing(va) && !ismissing(vb) &&
                    ((va isa Real && vb isa Real) ? isapprox(Float64(va), Float64(vb); rtol = 1e-12, atol = 1e-12) : isequal(va, vb)))
            if !same
                push!(rows_out, i); push!(cols_out, c)
                push!(left_out, ismissing(va) ? "" : string(va))
                push!(right_out, ismissing(vb) ? "" : string(vb))
                push!(status_out, i > n_rows(a) ? "Extra Row in With" : i > n_rows(b) ? "Extra Row in Main" : "Value Differs")
            end
        end
    end
    if isempty(status_out)
        push!(rows_out, 0); push!(cols_out, "(All)"); push!(left_out, a.name); push!(right_out, b.name); push!(status_out, "Identical")
    end
    df = DataFrame("Row" => rows_out, "Column" => cols_out, "Left Value" => left_out,
                   "Right Value" => right_out, "Status" => status_out)
    script = "$(_ref(a)) << Compare Data Tables( With( $(_ref(b)) ), Output Table( $(_quote(outname)) ) );"
    return _derive(df, outname, script, a)
end

"""
    anonymize_table(dt; columns = nothing, seed = nothing, name = nothing) -> DataTable

Return a derived copy of `dt` with selected (or all) columns anonymized:
character/nominal labels are consistently mapped to `Level_1`, `Level_2`, …
and continuous numeric columns receive centered rescaling/noise using `seed`.
"""
function anonymize_table(dt::DataTable; columns = nothing, seed = nothing, name = nothing)
    cols = columns === nothing ? column_names(dt) : _check_columns(dt, columns)
    isempty(cols) && throw(ArgumentError("anonymize_table needs at least one column."))
    target_set = Set(cols)
    rng = seed === nothing ? Random.MersenneTwister(42) : Random.MersenneTwister(Int(seed))
    outname = name === nothing ? "Anonymized $(dt.name)" : String(name)
    newcols = Column[]
    for c in dt.columns
        if !(c.name in target_set)
            push!(newcols, Column(c.name, copy(c.data), c.modeling_type, c.data_type, copy(c.properties)))
            continue
        end
        if c.data_type === :Numeric && c.modeling_type === :Continuous
            fin = Float64[Float64(v) for v in c.data if v isa Real && isfinite(v)]
            σ = length(fin) > 1 ? std(fin) : 1.0
            σ = σ > 0 ? σ : 1.0
            μ = isempty(fin) ? 0.0 : mean(fin)
            shift = randn(rng) * σ
            out_v = Union{Missing,Float64}[
                (v isa Real && isfinite(v)) ? (Float64(v) - μ) / σ * 10.0 + 50.0 + shift + 0.05 * randn(rng) : missing
                for v in c.data
            ]
            push!(newcols, Column(c.name, out_v, c.modeling_type, :Numeric, ColumnProperty[]))
        else
            mapping = Dict{Any,String}()
            out_s = Union{Missing,String}[]
            for v in c.data
                if ismissing(v)
                    push!(out_s, missing)
                else
                    lbl = get!(mapping, v) do
                        "Level_$(length(mapping) + 1)"
                    end
                    push!(out_s, lbl)
                end
            end
            push!(newcols, Column(c.name, out_s, :Nominal, :Character, ColumnProperty[]))
        end
    end
    out = DataTable(outname; columns = newcols, row_states = copy(dt.row_states))
    script = "$(_ref(dt)) << Anonymize( Columns( $(_cols(cols)) ), Output Table( $(_quote(outname)) ) );"
    push!(out.table_scripts, TableScript("Source", script))
    return out
end
