# ---------------------------------------------------------------------------
# Formula evaluator — tree-walking interpreter with a row context
#
# Values: Float64 | String | missing | Vector{Any} (lists). Comparisons yield
# 1.0 / 0.0 (the language has no boolean type); `If` tests non-zero. Missing
# propagates through arithmetic and comparisons. Division by zero, logs of
# non-positive numbers and NaN results become missing (Inferred).
# ---------------------------------------------------------------------------

mutable struct FormulaEnv
    dt::DataTable
    row::Int
    scopes::Vector{Dict{Symbol,Any}}
    rng::Random.AbstractRNG
    cache::Dict{Any,Any}          # column aggregates, computed once per evaluation
end

FormulaEnv(dt::DataTable; rng::Random.AbstractRNG = Random.default_rng()) =
    FormulaEnv(dt, 1, [Dict{Symbol,Any}()], rng, Dict{Any,Any}())

# Name lookup / assignment ---------------------------------------------------

function _lookup(env::FormulaEnv, name::Symbol)
    for s in Iterators.reverse(env.scopes)
        haskey(s, name) && return s[name]
    end
    throw(ArgumentError("Unknown name '$name'."))
end

function _assign!(env::FormulaEnv, name::Symbol, value)
    for s in Iterators.reverse(env.scopes)
        haskey(s, name) && (s[name] = value; return value)
    end
    env.scopes[end][name] = value
    return value
end

# Truthiness and coercion ----------------------------------------------------

_truth(::Missing) = missing
_truth(v::Bool) = v
_truth(v::Real) = v != 0
_truth(v) = throw(ArgumentError("A condition must be numeric, got $(repr(v))."))

_bool(b::Bool) = b ? 1.0 : 0.0

_clean(x::Float64) = isnan(x) ? missing : x
_clean(x) = x

function _number(v, what)
    v === missing && return missing
    v isa Real && return Float64(v)
    throw(ArgumentError("$what expects a number, got $(repr(v))."))
end

function _int(v, what)
    x = _number(v, what)
    x === missing && throw(ArgumentError("$what expects a number, got missing."))
    isinteger(x) || throw(ArgumentError("$what expects an integer, got $x."))
    return Int(x)
end

_string(v, what) = v isa AbstractString ? String(v) :
                   throw(ArgumentError("$what expects a string, got $(repr(v))."))

function _arity(name, args, lo, hi = lo)
    lo <= length(args) <= hi || throw(ArgumentError(
        hi == lo ? "$name expects $lo argument(s), got $(length(args))." :
                   "$name expects $lo to $hi arguments, got $(length(args))."))
    return nothing
end

# Column access ---------------------------------------------------------------

function _column_vector(env::FormulaEnv, name::AbstractString)
    has_column(env.dt, name) || throw(ArgumentError("Unknown column ':$name'."))
    return env.dt[name]
end

_cell(env::FormulaEnv, name::AbstractString) = _column_vector(env, name)[env.row]

# Evaluation -------------------------------------------------------------------

evaluate(x::Float64, ::FormulaEnv) = x
evaluate(x::AbstractString, ::FormulaEnv) = String(x)
evaluate(::Missing, ::FormulaEnv) = missing
evaluate(x::Bool, ::FormulaEnv) = _bool(x)
evaluate(x::Real, ::FormulaEnv) = Float64(x)
evaluate(name::Symbol, env::FormulaEnv) = _lookup(env, name)

function evaluate(e::Expr, env::FormulaEnv)
    h = e.head
    if h === :col
        return _cell(env, e.args[1])
    elseif h === :list
        return Any[evaluate(a, env) for a in e.args]
    elseif h === :block
        v = missing
        for a in e.args; v = evaluate(a, env); end
        return v
    elseif h === :index
        return _eval_index(e, env)
    elseif h === :call
        return _eval_call(e.args[1], e.args[2:end], env)
    end
    throw(ArgumentError("Unsupported expression node :$h."))
end

function _eval_index(e::Expr, env::FormulaEnv)
    base = e.args[1]
    length(e.args) == 2 ||
        throw(ArgumentError("Matrix indexing with $(length(e.args) - 1) subscripts is not supported yet."))
    vec = base isa Expr && base.head === :col ? _column_vector(env, base.args[1]) : evaluate(base, env)
    vec isa AbstractVector || throw(ArgumentError("Cannot index into $(repr(vec))."))
    i = _int(evaluate(e.args[2], env), "an index")
    1 <= i <= length(vec) || throw(ArgumentError("Index $i is outside 1:$(length(vec))."))
    return vec[i]
end

# Special forms receive unevaluated arguments; everything else is a function.
const _SPECIAL_FORMS = Set([:if, :ifmz, :match, :matchmz, :and, :or, :assign,
                            :summation, :product, :local, :lag,
                            :colmean, :colstddev, :colmin, :colmax, :colsum, :coln,
                            :colnmissing, :colquantile, :colstandardize])

function _eval_call(head::Symbol, args::Vector{Any}, env::FormulaEnv)
    head in _SPECIAL_FORMS && return _eval_special(head, args, env)
    f = get(_FUNCTIONS, head, nothing)
    f === nothing && throw(ArgumentError("Unknown function '$(_display_name(head))'."))
    return f(env, Any[evaluate(a, env) for a in args])
end

function _eval_special(head::Symbol, args::Vector{Any}, env::FormulaEnv)
    if head === :if || head === :ifmz
        mz = head === :ifmz
        i = 1
        while i + 1 <= length(args)
            t = _truth(evaluate(args[i], env))
            if t === missing
                mz || return missing
            elseif t
                return evaluate(args[i+1], env)
            end
            i += 2
        end
        return i == length(args) ? evaluate(args[i], env) : missing
    elseif head === :match || head === :matchmz
        mz = head === :matchmz
        length(args) >= 1 || throw(ArgumentError("Match expects at least one argument."))
        x = evaluate(args[1], env)
        mz && x === missing && (x = 0.0)
        i = 2
        while i + 1 <= length(args)
            v = evaluate(args[i], env)
            mz && v === missing && (v = 0.0)
            _same(x, v) && return evaluate(args[i+1], env)
            i += 2
        end
        return i == length(args) ? evaluate(args[i], env) : missing
    elseif head === :and
        _arity("&", args, 2)
        a = _truth(evaluate(args[1], env))
        a === false && return 0.0
        b = _truth(evaluate(args[2], env))
        b === false && return 0.0
        (a === missing || b === missing) && return missing
        return 1.0
    elseif head === :or
        _arity("|", args, 2)
        a = _truth(evaluate(args[1], env))
        a === true && return 1.0
        b = _truth(evaluate(args[2], env))
        b === true && return 1.0
        (a === missing || b === missing) && return missing
        return 0.0
    elseif head === :assign
        _arity("=", args, 2)
        args[1] isa Symbol || throw(ArgumentError("Only names can be assigned."))
        return _assign!(env, args[1], evaluate(args[2], env))
    elseif head === :summation || head === :product
        name = head === :summation ? "Summation" : "Product"
        _arity(name, args, 3)
        a1 = args[1]
        (a1 isa Expr && a1.head === :call && a1.args[1] === :assign && a1.args[2] isa Symbol) ||
            throw(ArgumentError("$name expects `i = start` as its first argument."))
        var = a1.args[2]
        lo = _int(evaluate(a1.args[3], env), "$name start")
        hi = _int(evaluate(args[2], env), "$name end")
        push!(env.scopes, Dict{Symbol,Any}())
        try
            acc = head === :summation ? 0.0 : 1.0
            for k in lo:hi
                env.scopes[end][var] = Float64(k)
                v = _number(evaluate(args[3], env), name)
                v === missing && return missing
                acc = head === :summation ? acc + v : acc * v
            end
            return acc
        finally
            pop!(env.scopes)
        end
    elseif head === :local
        length(args) >= 1 || throw(ArgumentError("Local expects a list of names and a body."))
        decl = args[1]
        (decl isa Expr && decl.head === :list) ||
            throw(ArgumentError("Local expects {names…} as its first argument."))
        scope = Dict{Symbol,Any}()
        for d in decl.args
            if d isa Symbol
                scope[d] = missing
            elseif d isa Expr && d.head === :call && d.args[1] === :assign && d.args[2] isa Symbol
                scope[d.args[2]] = evaluate(d.args[3], env)
            else
                throw(ArgumentError("Local declarations must be names or `name = value`."))
            end
        end
        push!(env.scopes, scope)
        try
            v = missing
            for a in args[2:end]; v = evaluate(a, env); end
            return v
        finally
            pop!(env.scopes)
        end
    elseif head === :lag
        _arity("Lag", args, 1, 2)
        k = length(args) == 2 ? _int(evaluate(args[2], env), "Lag offset") : 1
        r = env.row - k
        (1 <= r <= n_rows(env.dt)) || return missing
        saved = env.row
        env.row = r
        try
            return evaluate(args[1], env)
        finally
            env.row = saved
        end
    else
        return _eval_col_aggregate(head, args, env)
    end
end

_same(a::Missing, b::Missing) = true
_same(::Missing, b) = false
_same(a, ::Missing) = false
_same(a::Real, b::Real) = a == b
_same(a::AbstractString, b::AbstractString) = a == b
_same(a, b) = false

# Column aggregates: argument is a column reference; computed once and cached.
function _eval_col_aggregate(head::Symbol, args::Vector{Any}, env::FormulaEnv)
    name = _display_name(head)
    _arity(name, args, head === :colquantile ? 2 : 1)
    c = args[1]
    (c isa Expr && c.head === :col) ||
        throw(ArgumentError("$name expects a column reference such as :x."))
    col = c.args[1]
    vec = _column_vector(env, col)
    extra = head === :colquantile ? _number(evaluate(args[2], env), "$name probability") : nothing
    key = (head, col, extra)
    if head === :colstandardize
        m, s = get!(env.cache, key) do
            vals = _numeric_values(vec)
            length(vals) > 1 ? (mean(vals), std(vals)) : (missing, missing)
        end
        x = vec[env.row]
        (x === missing || m === missing || s === missing || s == 0) && return missing
        return (Float64(x) - m) / s
    end
    return get!(env.cache, key) do
        if head === :colnmissing
            Float64(count(ismissing, vec))
        else
            vals = _numeric_values(vec)
            if head === :coln
                Float64(length(vals))
            elseif isempty(vals)
                missing
            elseif head === :colmean;   mean(vals)
            elseif head === :colstddev; length(vals) > 1 ? std(vals) : missing
            elseif head === :colmin;    minimum(vals)
            elseif head === :colmax;    maximum(vals)
            elseif head === :colsum;    sum(vals)
            elseif head === :colquantile
                extra === missing && throw(ArgumentError("$name expects a probability."))
                0 <= extra <= 1 || throw(ArgumentError("$name probability must lie in [0, 1]."))
                quantile(vals, extra)
            end
        end
    end
end

function _numeric_values(vec::AbstractVector)
    out = Float64[]
    for v in vec
        v === missing && continue
        v isa Real || throw(ArgumentError("Column aggregates need a numeric column."))
        push!(out, Float64(v))
    end
    return out
end
