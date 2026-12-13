# Desktop backend for the 9 implemented Tables menu operations:
# Summary, Subset, Sort, Stack, Split, Transpose, Join, Concatenate, Missing Data Pattern.
# All computations run through JDoEData operations and preserve session script history.

const _QUERY_HISTORY = Ref{Vector{Dict{String,Any}}}(Dict{String,Any}[])

function _record_query_run!(source::AbstractString, sql::AbstractString, rows::Int,
                            elapsed_ms::Float64, status::AbstractString = "completed")
    entry = Dict{String,Any}(
        "id" => length(_QUERY_HISTORY[]) + 1,
        "source" => String(source),
        "sql" => String(sql),
        "rows" => rows,
        "elapsed_ms" => round(elapsed_ms; digits = 1),
        "status" => String(status),
    )
    push!(_QUERY_HISTORY[], entry)
    length(_QUERY_HISTORY[]) > 50 && popfirst!(_QUERY_HISTORY[])
    return entry
end

function _query_builder_sql(table_name::AbstractString, cols::Vector{String},
                            where_expr::AbstractString, group::Vector{String},
                            stats::Vector{Pair{Symbol,Symbol}}, order_by::AbstractString,
                            descending::Bool, distinct::Bool, limit::Int,
                            other_name::AbstractString, join_kind::AbstractString)
    sel_parts = String[]
    if !isempty(group) || !isempty(stats)
        append!(sel_parts, group)
        for (st, c) in stats
            push!(sel_parts, uppercase(string(st)) * "(" * string(c) * ")")
        end
    elseif isempty(cols)
        push!(sel_parts, "*")
    else
        append!(sel_parts, cols)
    end
    buf = IOBuffer()
    print(buf, distinct ? "SELECT DISTINCT " : "SELECT ", join(sel_parts, ", "))
    print(buf, "\nFROM \"", table_name, "\"")
    if !isempty(other_name)
        jk = join_kind == "cartesian" ? "CROSS JOIN" : "INNER JOIN"
        print(buf, "\n", jk, " \"", other_name, "\"")
    end
    !isempty(strip(where_expr)) && print(buf, "\nWHERE ", strip(where_expr))
    !isempty(group) && print(buf, "\nGROUP BY ", join(group, ", "))
    !isempty(strip(order_by)) && print(buf, "\nORDER BY ", strip(order_by), descending ? " DESC" : " ASC")
    limit > 0 && print(buf, "\nLIMIT ", limit)
    print(buf, ";")
    return String(take!(buf))
end

function _tables_load_other(path::AbstractString)
    p = abspath(expanduser(url_to_path(String(strip(path)))))
    isfile(p) || throw(ArgumentError("Data file not found: $p"))
    return lowercase(splitext(p)[2]) == ".jdoe" ? load_table(p) : read_document(p)
end

function _tables_opt_name(request::AbstractDict, key::String)
    raw = get(request, key, nothing)
    raw === nothing && return nothing
    s = strip(String(raw))
    return isempty(s) ? nothing : s
end

function _tables_publish!(out::DataTable)
    src = source_script(out)
    log = copy(SESSION[].script)
    src === nothing || push!(log, src)
    SESSION[] = Session(out, out.name, log)
    _desktop_clear_report!()
    _DESKTOP_OFFSET[] = 0
    return Dict{String,Any}(
        "created_table" => true,
        "name" => out.name,
        "rows" => n_rows(out),
        "cols" => n_cols(out),
    )
end

function _desktop_tables(request::AbstractDict, operation::String)
    if operation == "table_op_inspect"
        path = _desktop_string(request, "path")
        other = _tables_load_other(path)
        return Dict{String,Any}(
            "path" => abspath(expanduser(url_to_path(path))),
            "name" => other.name,
            "rows" => n_rows(other),
            "columns" => column_names(other),
        )
    end
    operation == "table_op_run" || throw(ArgumentError("Unknown table operation '$operation'."))
    table = _desktop_current_table(request)
    kind = lowercase(strip(_desktop_string(request, "kind")))
    outname = _tables_opt_name(request, "output_name")

    if kind == "summary"
        group = _desktop_names(request, "group"; default = String[])
        raw_stats = get(request, "stats", Any[])
        raw_stats isa AbstractVector || throw(ArgumentError("'stats' must be an array."))
        specs = Pair{Symbol,Symbol}[]
        for item in raw_stats
            item isa AbstractDict || throw(ArgumentError("Each summary statistic must be an object."))
            st = lowercase(strip(_desktop_string(item, "stat")))
            col = _desktop_string(item, "column")
            push!(specs, Symbol(st) => Symbol(col))
        end
        isempty(group) && isempty(specs) &&
            throw(ArgumentError("Summary needs at least one Group column or one Statistic."))
        out = summarize(table; group = isempty(group) ? nothing : group, stats = specs, name = outname)
        return _tables_publish!(out)

    elseif kind == "subset"
        rows_mode = lowercase(strip(_desktop_string(request, "rows_mode"; default = "selected")))
        rows_arg = rows_mode == "all" ? :all :
                   rows_mode == "selected" ? :selected :
                   throw(ArgumentError("Subset rows_mode must be 'selected' or 'all'."))
        cols_mode = lowercase(strip(_desktop_string(request, "columns_mode"; default = "all")))
        cols_arg = if cols_mode == "all"
            nothing
        elseif cols_mode == "selected"
            cols = _desktop_names(request, "columns"; default = String[])
            isempty(cols) && throw(ArgumentError("Select at least one column for Subset."))
            cols
        else
            throw(ArgumentError("Subset columns_mode must be 'all' or 'selected'."))
        end
        out = subset_table(table; rows = rows_arg, columns = cols_arg, name = outname)
        return _tables_publish!(out)

    elseif kind == "sort"
        by = _desktop_names(request, "by"; default = String[])
        isempty(by) && throw(ArgumentError("Sort requires at least one By column."))
        desc = _desktop_boolean(request, "descending"; default = false)
        replace_tbl = _desktop_boolean(request, "replace"; default = false)
        if replace_tbl
            get(table.metadata, "locked", false) &&
                throw(ArgumentError("The data table is locked. Unlock it or uncheck Replace Table."))
            stmt = sort_rows!(table, by; descending = desc)
            record!(SESSION[], stmt)
            _desktop_clear_report!()
            return Dict{String,Any}(
                "created_table" => false,
                "name" => table.name,
                "rows" => n_rows(table),
                "cols" => n_cols(table),
            )
        else
            copy_dt = deepcopy(table)
            stmt = sort_rows!(copy_dt, by; descending = desc)
            copy_dt.name = outname === nothing ? "Sorted $(table.name)" : outname
            push!(copy_dt.table_scripts, TableScript("Source", stmt))
            return _tables_publish!(copy_dt)
        end

    elseif kind == "stack"
        cols = _desktop_names(request, "columns"; default = String[])
        isempty(cols) && throw(ArgumentError("Stack requires at least one column."))
        src_label = _desktop_string(request, "source_label"; default = "Label")
        data_col = _desktop_string(request, "stacked_data"; default = "Data")
        drop_other = _desktop_boolean(request, "drop_other_columns"; default = true)
        out = stack_table(table, cols; source_label = src_label, stacked_data = data_col,
                          drop_other_columns = drop_other, name = outname)
        return _tables_publish!(out)

    elseif kind == "split"
        split_by = _desktop_string(request, "split_by")
        split_col = _desktop_string(request, "split")
        group = _desktop_names(request, "group"; default = String[])
        rem_str = lowercase(strip(_desktop_string(request, "remaining"; default = "drop_all")))
        rem = rem_str == "keep_all" ? :keep_all :
              rem_str == "drop_all" ? :drop_all :
              throw(ArgumentError("Remaining columns must be 'drop_all' or 'keep_all'."))
        out = split_table(table; split_by = split_by, split = split_col,
                          group = isempty(group) ? nothing : group, remaining = rem, name = outname)
        return _tables_publish!(out)

    elseif kind == "transpose"
        cols = _desktop_names(request, "columns"; default = String[])
        isempty(cols) && throw(ArgumentError("Transpose requires at least one column."))
        by = _desktop_names(request, "by"; default = String[])
        lbl = _tables_opt_name(request, "label")
        out = transpose_table(table, cols; by = isempty(by) ? nothing : by, label = lbl, name = outname)
        return _tables_publish!(out)

    elseif kind == "join"
        other = _tables_load_other(_desktop_string(request, "other_path"))
        jkind_str = lowercase(strip(_desktop_string(request, "join_kind"; default = "matching")))
        jkind = Symbol(jkind_str)
        jkind in (:matching, :cartesian, :by_row_number) ||
            throw(ArgumentError("Join kind must be matching, cartesian or by_row_number."))
        on_pairs = nothing
        if jkind === :matching
            raw_on = get(request, "on", Any[])
            raw_on isa AbstractVector && !isempty(raw_on) ||
                throw(ArgumentError("Join by matching columns requires at least one matching pair."))
            on_pairs = Pair{String,String}[]
            for p in raw_on
                p isa AbstractDict || throw(ArgumentError("Each matching pair must be an object."))
                push!(on_pairs, _desktop_string(p, "left") => _desktop_string(p, "right"))
            end
        end
        dm = (_desktop_boolean(request, "drop_multiples_left"; default = false),
              _desktop_boolean(request, "drop_multiples_right"; default = false))
        inm = (_desktop_boolean(request, "include_nonmatches_left"; default = false),
               _desktop_boolean(request, "include_nonmatches_right"; default = false))
        preserve = _desktop_boolean(request, "preserve_order"; default = true)
        out = join_tables(table, other; kind = jkind, on = on_pairs,
                          drop_multiples = dm, include_nonmatches = inm,
                          preserve_order = preserve, name = outname)
        return _tables_publish!(out)

    elseif kind == "concatenate"
        other = _tables_load_other(_desktop_string(request, "other_path"))
        append_in_place = _desktop_boolean(request, "append"; default = false)
        if append_in_place
            get(table.metadata, "locked", false) &&
                throw(ArgumentError("The data table is locked. Unlock it or uncheck Append to First Table."))
            stmt = concatenate!(table, other)
            record!(SESSION[], stmt)
            _desktop_clear_report!()
            return Dict{String,Any}(
                "created_table" => false,
                "name" => table.name,
                "rows" => n_rows(table),
                "cols" => n_cols(table),
            )
        else
            out = concatenate(table, other; name = outname)
            return _tables_publish!(out)
        end

    elseif kind == "missing_pattern"
        cols = _desktop_names(request, "columns"; default = String[])
        isempty(cols) && throw(ArgumentError("Missing Data Pattern requires at least one column."))
        out = missing_data_pattern(table, cols; name = outname)
        return _tables_publish!(out)

    elseif kind == "update"
        get(table.metadata, "locked", false) &&
            throw(ArgumentError("The data table is locked. Unlock it before updating."))
        other = _tables_load_other(_desktop_string(request, "other_path"))
        raw_on = get(request, "on", Any[])
        on_pairs = Pair{String,String}[]
        if raw_on isa AbstractVector
            for p in raw_on
                p isa AbstractDict || throw(ArgumentError("Each matching pair must be an object."))
                push!(on_pairs, _desktop_string(p, "left") => _desktop_string(p, "right"))
            end
        end
        ignore_m = _desktop_boolean(request, "ignore_missing"; default = true)
        stmt = update_table!(table, other; on = isempty(on_pairs) ? nothing : on_pairs, ignore_missing = ignore_m)
        record!(SESSION[], stmt)
        _desktop_clear_report!()
        return Dict{String,Any}("created_table" => false, "name" => table.name,
                                "rows" => n_rows(table), "cols" => n_cols(table))

    elseif kind == "compare"
        other = _tables_load_other(_desktop_string(request, "other_path"))
        out = compare_tables(table, other; name = outname)
        return _tables_publish!(out)

    elseif kind == "anonymize"
        cols = _desktop_names(request, "columns"; default = String[])
        seed_raw = get(request, "seed", nothing)
        seed = (seed_raw === nothing || (seed_raw isa AbstractString && isempty(strip(seed_raw)))) ? nothing :
               (seed_raw isa AbstractString ? parse(Int, strip(seed_raw)) : Int(seed_raw))
        out = anonymize_table(table; columns = isempty(cols) ? nothing : cols, seed = seed, name = outname)
        return _tables_publish!(out)

    elseif kind == "query_builder"
        t0 = time_ns()
        cols = _desktop_names(request, "columns"; default = String[])
        where_expr = strip(_desktop_string(request, "where"; default = "", empty = true))
        group = _desktop_names(request, "group"; default = String[])
        raw_stats = get(request, "stats", Any[])
        raw_stats isa AbstractVector || throw(ArgumentError("'stats' must be an array."))
        specs = Pair{Symbol,Symbol}[]
        for item in raw_stats
            item isa AbstractDict || throw(ArgumentError("Each aggregation must be an object."))
            st = lowercase(strip(_desktop_string(item, "stat")))
            c = _desktop_string(item, "column")
            push!(specs, Symbol(st) => Symbol(c))
        end
        order_by = strip(_desktop_string(request, "order_by"; default = "", empty = true))
        descending = _desktop_boolean(request, "descending"; default = false)
        distinct_rows = _desktop_boolean(request, "distinct"; default = false)
        row_limit = _desktop_integer(request, "limit"; default = 0, min = 0)
        preview_only = _desktop_boolean(request, "preview_only"; default = false)
        other_path = strip(_desktop_string(request, "other_path"; default = "", empty = true))
        jkind_str = lowercase(strip(_desktop_string(request, "join_kind"; default = "matching")))
        other_name = ""

        work = table
        if !isempty(other_path)
            other = _tables_load_other(other_path)
            other_name = other.name
            jkind = Symbol(jkind_str)
            jkind in (:matching, :cartesian, :by_row_number) ||
                throw(ArgumentError("Join kind must be matching, cartesian or by_row_number."))
            on_pairs = nothing
            if jkind === :matching
                raw_on = get(request, "on", Any[])
                raw_on isa AbstractVector && !isempty(raw_on) ||
                    throw(ArgumentError("Matching join requires at least one key pair."))
                on_pairs = Pair{String,String}[_desktop_string(p, "left") => _desktop_string(p, "right") for p in raw_on]
            end
            work = join_tables(work, other; kind = jkind, on = on_pairs, preserve_order = true)
        end

        sql = _query_builder_sql(table.name, cols, where_expr, group, specs, order_by,
                                 descending, distinct_rows, row_limit, other_name, jkind_str)

        if !isempty(where_expr)
            mask_vals = evaluate_formula(work, where_expr)
            keep_rows = Int[i for (i, v) in enumerate(mask_vals)
                            if !ismissing(v) && (v === true || (v isa Real && !(v isa Bool) && v != 0))]
            work = subset_table(work; rows = keep_rows, columns = column_names(work))
        end

        if !isempty(group) || !isempty(specs)
            work = summarize(work; group = isempty(group) ? nothing : group, stats = specs, name = outname)
        elseif !isempty(cols)
            work = subset_table(work; rows = :all, columns = cols, name = outname)
        else
            work = subset_table(work; rows = :all, columns = column_names(work), name = outname)
        end

        if distinct_rows && n_rows(work) > 1
            seen = Set{Tuple}()
            keep = Int[]
            for r in 1:n_rows(work)
                key = Tuple(c.data[r] for c in work.columns)
                if !(key in seen)
                    push!(seen, key)
                    push!(keep, r)
                end
            end
            work = subset_table(work; rows = keep, columns = column_names(work), name = work.name)
        end

        if !isempty(order_by)
            has_column(work, order_by) || throw(ArgumentError("ORDER BY column '$order_by' is not in query output."))
            sort_rows!(work, [order_by]; descending = descending)
        end

        if row_limit > 0 && n_rows(work) > row_limit
            work = subset_table(work; rows = collect(1:row_limit), columns = column_names(work), name = work.name)
        end

        outname !== nothing && (work.name = outname)
        elapsed_ms = (time_ns() - t0) / 1e6
        _record_query_run!("Query Builder ($(table.name))", sql, n_rows(work), elapsed_ms,
                           preview_only ? "preview" : "completed")

        if preview_only
            pv = table_preview(work; maxrows = 50, offset = 0)
            return Dict{String,Any}(
                "preview" => true,
                "sql" => sql,
                "total_rows" => n_rows(work),
                "total_cols" => n_cols(work),
                "columns" => pv.columns,
                "rows" => pv.rows,
                "elapsed_ms" => round(elapsed_ms; digits = 1),
            )
        else
            res = _tables_publish!(work)
            res["sql"] = sql
            res["elapsed_ms"] = round(elapsed_ms; digits = 1)
            return res
        end

    else
        throw(ArgumentError("Unsupported Tables operation '$kind'."))
    end
end
