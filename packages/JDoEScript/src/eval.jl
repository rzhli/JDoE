# ---------------------------------------------------------------------------
# Script evaluator — tree-walking interpreter
#
# Values: Float64 | String | missing | Vector{Any} (lists) | Matrix{Float64}
#         | DataTable | AnalysisReport | ScriptCode | ScriptFunction
# Comparisons yield 1.0 / 0.0; conditions are true when non-zero. Assignment
# goes to the nearest existing binding, else to the enclosing function's
# scope (inside a function) or the globals. Messages (`<<`) run against
# `DataTable` and `AnalysisReport` values; everything else is an error with
# a message naming the unsupported item. `Expr(...)` arguments are kept
# unevaluated; nothing is ever run through `Base.eval`.
# ---------------------------------------------------------------------------

"Unevaluated script code, as produced by `Expr( ... )`."
struct ScriptCode
    expr::Any
end

"A function value: `Function( { params }, body )`."
struct ScriptFunction
    params::Vector{Symbol}
    body::Any
end

struct _ReturnSignal
    value::Any
end

struct _BreakSignal end

struct _ContinueSignal end

mutable struct ScriptEnv
    globals::Dict{Symbol,Any}
    scopes::Vector{Dict{Symbol,Any}}
    table::Union{Nothing,DataTable}
    rng::Random.AbstractRNG
    out::IO
    spans::IdDict{Expr,UnitRange{Int}}
    src::String
end

function ScriptEnv(; rng::Random.AbstractRNG = Random.default_rng(), out::IO = stdout)
    return ScriptEnv(Dict{Symbol,Any}(), Dict{Symbol,Any}[], nothing, rng, out,
                     IdDict{Expr,UnitRange{Int}}(), "")
end

const _EMPTY_TABLE = DataTable("script"; columns = Column[])

_formula_env(env::ScriptEnv) =
    FormulaEnv(env.table === nothing ? _EMPTY_TABLE : env.table; rng = env.rng)

_spell(name::Symbol) = String(name)

# Name lookup / assignment ----------------------------------------------------

function _lookup_script(env::ScriptEnv, name::Symbol)
    for s in Iterators.reverse(env.scopes)
        haskey(s, name) && return s[name]
    end
    haskey(env.globals, name) && return env.globals[name]
    throw(ArgumentError("Unknown name '$(_spell(name))'."))
end

_table_watch!(env::ScriptEnv, v::DataTable) = (env.table = v; nothing)
_table_watch!(env::ScriptEnv, _) = nothing

function _assign_script!(env::ScriptEnv, name::Symbol, value)
    for s in Iterators.reverse(env.scopes)
        if haskey(s, name)
            s[name] = value
            _table_watch!(env, value)
            return value
        end
    end
    if isempty(env.scopes) || haskey(env.globals, name)
        env.globals[name] = value
    else
        env.scopes[end][name] = value
    end
    _table_watch!(env, value)
    return value
end

# Truthiness ------------------------------------------------------------------

_truth_script(::Missing) = missing
_truth_script(v::Bool) = v
_truth_script(v::Real) = v != 0
_truth_script(v) = throw(ArgumentError("A condition must be numeric, got $(repr(v))."))

_str_value(v::Missing) = "."
_str_value(v::AbstractString) = String(v)
_str_value(v) = string(v)

_script_repr(v::Missing) = "."
_script_repr(v::AbstractString) = String(v)
_script_repr(v) = string(v)

# Expression evaluation -------------------------------------------------------

function evaluate_script(e, env::ScriptEnv)
    if e isa Expr
        h = e.head
        h === :call && return _eval_script_call(e.args[1]::Symbol, e.args[2:end], env)
        h === :send && return _eval_script_send(e.args[1], e.args[2], env)
        h === :list && return Any[evaluate_script(a, env) for a in e.args]
        h === :matrix && return _eval_script_matrix(e.args, env)
        h === :block && return _eval_script_block(e.args, env)
        h === :index && return _eval_script_index(e, env)
        h === :message && throw(ArgumentError(
            "A '<<message' argument is only valid inside a platform command."))
        h === :col && throw(ArgumentError(
            "A column reference (:$(_str_value(e.args[1]))) is only valid inside a " *
            "command or function that takes columns."))
        throw(ArgumentError("Unsupported expression '$(h)'."))
    elseif e isa Symbol
        return _lookup_script(env, e)
    else
        return e                     # literals: Float64, String, Missing
    end
end

function _eval_script_block(stmts, env::ScriptEnv)
    v = missing
    for s in stmts
        v = evaluate_script(s, env)
    end
    return v
end

# `:Col[i]` addresses a cell of the current data table (reads and indexed
# writes); a column reference anywhere else stays an error. `_col_data`
# resolves the column and raises for a missing table or column.
_is_colref(x) = x isa Expr && x.head === :col

function _subscripts(raw, env::ScriptEnv)
    idx = Int[]
    for i in raw
        v = evaluate_script(i, env)
        v isa Real || throw(ArgumentError("A subscript must be a number."))
        push!(idx, round(Int, v))
    end
    return idx
end

function _eval_script_index(e::Expr, env::ScriptEnv)
    _is_colref(e.args[1]) &&
        return _col_data(env, e.args[1])[_subscripts(e.args[2:end], env)...]
    base = evaluate_script(e.args[1], env)
    base isa Missing && return missing
    return base[_subscripts(e.args[2:end], env)...]
end

function _eval_script_matrix(raw, env::ScriptEnv)
    items = Any[evaluate_script(a, env) for a in raw]
    isempty(items) && return Float64[]
    if all(v -> v isa AbstractVector, items)
        len = length(items[1])
        all(v -> length(v) == len, items) ||
            throw(ArgumentError("Matrix literal rows must all have the same length."))
        return permutedims(reduce(hcat, [Float64.(v) for v in items]))
    end
    return Float64[Float64(v) for v in items]
end

function _eval_script_call(head::Symbol, raw::Vector{Any}, env::ScriptEnv)
    head === :assign && return _eval_assign(raw, env)
    head === :increment && return _eval_incr(raw, env, 1.0)
    head === :decrement && return _eval_incr(raw, env, -1.0)
    head === :if && return _eval_if(raw, env)
    head === :for && return _eval_for(raw, env)
    head === :while && return _eval_while(raw, env)
    head === :function && return _eval_function(raw, env)
    if head === :return
        return throw(_ReturnSignal(isempty(raw) ? missing : evaluate_script(raw[1], env)))
    end
    head === :break && return throw(_BreakSignal())
    head === :continue && return throw(_ContinueSignal())
    if head === :throw
        msg = isempty(raw) ? "" : _str_value(evaluate_script(raw[1], env))
        throw(ArgumentError("Script error: " * msg))
    end
    head === :expr && return ScriptCode(length(raw) == 1 ? raw[1] : Expr(:block, raw...))
    head === :eval && return _eval_eval(raw, env)
    head === :evallist && return _eval_evallist(raw, env)
    head === :choose && return _eval_choose(raw, env)
    head === :show && return _eval_print(raw, env, true)
    head === :print && return _eval_print(raw, env, false)
    head === :namesdefaulttohere && return missing
    if head === :clearglobals
        empty!(env.globals)
        env.table = nothing
        return missing
    end
    head === :include && throw(ArgumentError(
        "Include( ... ) (loading script libraries) is not supported yet."))
    head === :send && return _eval_script_send(raw[1], raw[2], env)
    head === :and && return _eval_and(raw, env)
    head === :or && return _eval_or(raw, env)
    head === :maxcol && return _eval_col_stat(raw, env, maximum)
    head === :mincol && return _eval_col_stat(raw, env, minimum)
    head === :colmean && return _eval_col_stat(raw, env, v -> sum(v) / length(v))
    head === :colsum && return _eval_col_stat(raw, env, sum)
    head === :colnmissing && return _eval_col_missing(raw, env)

    head === :fitgroup && return _run_fit_group(env, raw)
    ch = get(_COMMANDS, head, nothing)
    ch === nothing || return _run_command(env, head, raw)

    vals = Any[evaluate_script(a, env) for a in raw]
    f = get(_SCRIPT_BUILTINS, head, nothing)
    f === nothing || return f(env, vals)
    g = lookup_formula_function(head)
    g === nothing || return g(_formula_env(env), vals)
    fv = get(env.globals, head, nothing)
    fv isa ScriptFunction && return _apply_function(fv, vals, env)
    throw(ArgumentError("Unknown function '$(_spell(head))'."))
end

# Special forms ---------------------------------------------------------------

function _eval_assign(raw::Vector{Any}, env::ScriptEnv)
    t = raw[1]
    if t isa Symbol
        return _assign_script!(env, t, evaluate_script(raw[2], env))
    elseif t isa Expr && t.head === :index
        v = evaluate_script(raw[2], env)
        if _is_colref(t.args[1])
            _col_data(env, t.args[1])[_subscripts(t.args[2:end], env)...] = v
            return v
        end
        base = evaluate_script(t.args[1], env)
        idx = _subscripts(t.args[2:end], env)
        base[idx...] = v
        return v
    end
    throw(ArgumentError("Cannot assign to this expression."))
end

function _eval_incr(raw::Vector{Any}, env::ScriptEnv, delta::Float64)
    t = raw[1]
    if t isa Symbol
        v = _lookup_script(env, t)
        v isa Real || throw(ArgumentError("Cannot increment a non-number."))
        return _assign_script!(env, t, v + delta)
    elseif t isa Expr && t.head === :index
        if _is_colref(t.args[1])
            data = _col_data(env, t.args[1])
            idx = _subscripts(t.args[2:end], env)
            data[idx...] = data[idx...] + delta
            return data[idx...]
        end
        base = evaluate_script(t.args[1], env)
        idx = _subscripts(t.args[2:end], env)
        base[idx...] = base[idx...] + delta
        return base[idx...]
    end
    throw(ArgumentError("Cannot increment this expression."))
end

function _eval_if(raw::Vector{Any}, env::ScriptEnv)
    c = _truth_script(evaluate_script(raw[1], env))
    c === missing && return missing
    c === true && return evaluate_script(raw[2], env)
    return length(raw) >= 3 ? evaluate_script(raw[3], env) : missing
end

function _eval_for(raw::Vector{Any}, env::ScriptEnv)
    4 <= length(raw) <= 4 ||
        throw(ArgumentError("For expects ( init, test, increment, body )."))
    evaluate_script(raw[1], env)
    while _truth_script(evaluate_script(raw[2], env)) === true
        stop = false
        try
            evaluate_script(raw[4], env)
        catch err
            err isa _BreakSignal && (stop = true)
            err isa _ContinueSignal || stop || rethrow()
        end
        stop && break
        evaluate_script(raw[3], env)
    end
    return missing
end

function _eval_while(raw::Vector{Any}, env::ScriptEnv)
    length(raw) == 2 || throw(ArgumentError("While expects ( test, body )."))
    while _truth_script(evaluate_script(raw[1], env)) === true
        stop = false
        try
            evaluate_script(raw[2], env)
        catch err
            err isa _BreakSignal && (stop = true)
            err isa _ContinueSignal || stop || rethrow()
        end
        stop && break
    end
    return missing
end

function _eval_function(raw::Vector{Any}, env::ScriptEnv)
    isempty(raw) && throw(ArgumentError("Function expects ( { params }, body )."))
    spec = raw[1]
    (spec isa Expr && spec.head === :list) ||
        throw(ArgumentError("Function expects a { params } list first."))
    params = Symbol[]
    for p in spec.args
        p isa Symbol || throw(ArgumentError("Function parameters must be names."))
        push!(params, p)
    end
    body = length(raw) >= 2 ? raw[2] : missing
    return ScriptFunction(params, body)
end

function _apply_function(f::ScriptFunction, vals::Vector{Any}, env::ScriptEnv)
    length(vals) == length(f.params) || throw(ArgumentError(
        "This function takes $(length(f.params)) arguments, got $(length(vals))."))
    scope = Dict{Symbol,Any}()
    for i in eachindex(f.params)
        scope[f.params[i]] = vals[i]
    end
    push!(env.scopes, scope)
    r = try
        evaluate_script(f.body, env)
    catch err
        err isa _ReturnSignal ? err.value : rethrow()
    finally
        pop!(env.scopes)
    end
    return r
end

function _eval_eval(raw::Vector{Any}, env::ScriptEnv)
    length(raw) == 1 || throw(ArgumentError("Eval takes one argument."))
    v = evaluate_script(raw[1], env)
    v isa ScriptCode && return evaluate_script(v.expr, env)
    v isa Expr && return evaluate_script(v, env)
    return v
end

function _eval_evallist(raw::Vector{Any}, env::ScriptEnv)
    out = Any[]
    for a in raw
        v = evaluate_script(a, env)
        if v isa AbstractVector
            for item in v
                push!(out, item isa ScriptCode ? evaluate_script(item.expr, env) : item)
            end
        else
            push!(out, v)
        end
    end
    return out
end

function _eval_choose(raw::Vector{Any}, env::ScriptEnv)
    isempty(raw) && throw(ArgumentError("Choose expects at least one argument."))
    k = evaluate_script(raw[1], env)
    k isa Real || throw(ArgumentError("Choose expects a numeric selector."))
    idx = clamp(round(Int, k), 1, length(raw) - 1)
    return evaluate_script(raw[1 + idx], env)
end

function _eval_print(raw::Vector{Any}, env::ScriptEnv, newline::Bool)
    for a in raw
        print(env.out, _script_repr(evaluate_script(a, env)))
        newline ? println(env.out) : print(env.out, " ")
    end
    !newline && print(env.out, "\n")
    return missing
end

function _eval_and(raw::Vector{Any}, env::ScriptEnv)
    a = _truth_script(evaluate_script(raw[1], env))
    a === false && return 0.0
    b = _truth_script(evaluate_script(raw[2], env))
    b === false && return 0.0
    (a === missing || b === missing) && return missing
    return 1.0
end

function _eval_or(raw::Vector{Any}, env::ScriptEnv)
    a = _truth_script(evaluate_script(raw[1], env))
    a === true && return 1.0
    b = _truth_script(evaluate_script(raw[2], env))
    b === true && return 1.0
    (a === missing || b === missing) && return missing
    return 0.0
end

function _colref_name(a)
    (a isa Expr && a.head === :col) ||
        throw(ArgumentError("Expected a column reference (:name)."))
    return a.args[1]::String
end

function _col_data(env::ScriptEnv, a)
    env.table === nothing &&
        throw(ArgumentError("No data table is current; run `dt = Sample Data()` or `Open(...)` first."))
    name = Symbol(_colref_name(a))
    has_column(env.table, name) ||
        throw(ArgumentError("The data table has no column $(name)."))
    return column(env.table, name).data
end

function _eval_col_stat(raw::Vector{Any}, env::ScriptEnv, f)
    length(raw) == 1 || throw(ArgumentError("This function takes one column argument."))
    data = _col_data(env, raw[1])
    vals = Float64[Float64(v) for v in data if v isa Real && isfinite(Float64(v))]
    isempty(vals) && return missing
    return Float64(f(vals))
end

function _eval_col_missing(raw::Vector{Any}, env::ScriptEnv)
    length(raw) == 1 || throw(ArgumentError("Col N Missing takes one column argument."))
    data = _col_data(env, raw[1])
    return Float64(count(v -> !(v isa Real) || isnan(Float64(v)), data))
end

# Message sends ---------------------------------------------------------------

function _eval_script_send(lhs, rhs, env::ScriptEnv)
    if lhs isa Expr && lhs.head === :col && rhs isa Expr && rhs.head === :call && rhs.args[1] === :setformula
        length(rhs.args) == 2 || throw(ArgumentError("Set Formula takes one expression."))
        env.table === nothing && throw(ArgumentError("No data table is current."))
        name = String(lhs.args[1])
        text = _span_text(env, rhs)
        text === nothing && throw(ArgumentError("Set Formula requires a statement parsed from text."))
        staged = deepcopy(env.table)
        set_property!(staged, name, Formula(text))
        refresh_formulas!(staged; rng=env.rng)
        env.table.columns = staged.columns
        return JDoEData._colref(name) * " << Set Formula( " * text * " );"
    end
    obj = evaluate_script(lhs, env)
    if rhs isa Symbol
        return _send_script(env, obj, rhs, Any[], rhs)
    elseif rhs isa Expr && rhs.head === :call
        return _send_script(env, obj, rhs.args[1]::Symbol, rhs.args[2:end], rhs)
    end
    throw(ArgumentError("The right side of '<<' must be a message name or call."))
end

_span_text(env::ScriptEnv, e) = begin
    r = get(env.spans, e, nothing)
    r === nothing ? nothing : strip(String(env.src[r]))
end

function _send_script(env::ScriptEnv, obj::DataTable, msg::Symbol, raw, rhs)
    if msg === :newcolumn
        length(raw) == 2 || throw(ArgumentError(
            "New Column expects ( \"name\", Formula( ... ) ) in this cut."))
        name = _str_value(evaluate_script(raw[1], env))
        spec = raw[2]
        (spec isa Expr && spec.head === :call && spec.args[1] === :formula) ||
            throw(ArgumentError("New Column expects a Formula( ... ) second argument in this cut."))
        text = _span_text(env, spec)
        text === nothing && throw(ArgumentError(
            "New Column with Formula is only supported for statements parsed from text."))
        return add_formula_column!(obj, name, text)
    elseif msg === :selectwhere
        length(raw) == 1 || throw(ArgumentError("Select Where takes one expression."))
        text = _span_text(env, rhs)
        text === nothing && throw(ArgumentError(
            "Select Where is only supported for statements parsed from text."))
        return select_where!(obj, text)
    elseif msg === :getname
        return obj.name
    elseif msg === :getnrows
        return Float64(n_rows(obj))
    elseif msg === :getcolumnnames
        return column_names(obj)
    end
    throw(ArgumentError("The '$(msg)' message on data tables is not implemented yet."))
end

function _send_script(env::ScriptEnv, obj::AnalysisReport, msg::Symbol, raw, rhs)
    msg === :getscript && return copy(obj.script)
    throw(ArgumentError("The '$(msg)' message on reports is not implemented yet."))
end

_send_script(env::ScriptEnv, obj, msg::Symbol, raw, rhs) = throw(ArgumentError(
    "No '$(msg)' message for a value of type $(typeof(obj))."))
