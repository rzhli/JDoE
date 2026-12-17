# ---------------------------------------------------------------------------
# Formula function library (Tier 1, census-driven — see spec §4)
#
# Each entry takes the evaluated arguments. Names are registered under their
# normalized form; `_display_name` recovers the reference spelling for
# messages and `list_formula_functions`.
# ---------------------------------------------------------------------------

const _FUNCTIONS = Dict{Symbol,Function}()
const _DISPLAY_NAMES = Dict{Symbol,String}()

_display_name(head::Symbol) = get(_DISPLAY_NAMES, head, String(head))

function _register!(display::AbstractString, f::Function)
    key = normalize_name(display)
    _FUNCTIONS[key] = f
    _DISPLAY_NAMES[key] = String(display)
    return nothing
end

# Numeric helpers ---------------------------------------------------------------

function _num1(f, name)
    return (env, args) -> begin
        _arity(name, args, 1)
        x = _number(args[1], name)
        x === missing ? missing : _clean(Float64(f(x)))
    end
end

function _num2(f, name)
    return (env, args) -> begin
        _arity(name, args, 2)
        a = _number(args[1], name); b = _number(args[2], name)
        (a === missing || b === missing) ? missing : _clean(Float64(f(a, b)))
    end
end

function _compare(f, name)
    return (env, args) -> begin
        _arity(name, args, 2)
        a, b = args[1], args[2]
        (a === missing || b === missing) && return missing
        if a isa Real && b isa Real
            return _bool(f(Float64(a), Float64(b)))
        elseif a isa AbstractString && b isa AbstractString
            return _bool(f(a, b))
        end
        throw(ArgumentError("$name cannot compare $(repr(a)) with $(repr(b))."))
    end
end

function _nary(f, name)
    return (env, args) -> begin
        isempty(args) && throw(ArgumentError("$name expects at least one argument."))
        vals = Float64[]
        for a in args
            x = _number(a, name)
            x === missing && return missing
            push!(vals, x)
        end
        _clean(Float64(f(vals)))
    end
end

# Arithmetic and comparison (the canonical heads the parser emits) --------------

_register!("Add", _num2(+, "+"))
_register!("Subtract", _num2(-, "-"))
_register!("Multiply", _num2(*, "*"))
_register!("Divide", (env, args) -> begin
    _arity("/", args, 2)
    a = _number(args[1], "/"); b = _number(args[2], "/")
    (a === missing || b === missing || b == 0) ? missing : _clean(a / b)
end)
_register!("Power", _num2((a, b) -> a^b, "^"))
_register!("Minus", _num1(-, "unary -"))
_register!("Not", (env, args) -> begin
    _arity("!", args, 1)
    t = _truth(args[1])
    t === missing ? missing : _bool(!t)
end)
_register!("Equal", _compare(==, "=="))
_register!("Not Equal", _compare(!=, "!="))
_register!("Less", _compare(<, "<"))
_register!("Less Or Equal", _compare(<=, "<="))
_register!("Greater", _compare(>, ">"))
_register!("Greater Or Equal", _compare(>=, ">="))
_register!("Concat", (env, args) -> begin
    _arity("||", args, 2)
    (args[1] === missing || args[2] === missing) && return missing
    _string(args[1], "||") * _string(args[2], "||")
end)

# Math --------------------------------------------------------------------------

_register!("Log", (env, args) -> begin
    _arity("Log", args, 1, 2)
    x = _number(args[1], "Log")
    x === missing && return missing
    x <= 0 && return missing
    if length(args) == 2
        b = _number(args[2], "Log base")
        (b === missing || b <= 0 || b == 1) && return missing
        return log(x) / log(b)
    end
    log(x)
end)
_register!("Log10", _num1(x -> x <= 0 ? NaN : log10(x), "Log10"))
_register!("Exp", _num1(exp, "Exp"))
_register!("Sqrt", _num1(x -> x < 0 ? NaN : sqrt(x), "Sqrt"))
_register!("Abs", _num1(abs, "Abs"))
_register!("Floor", _num1(floor, "Floor"))
_register!("Ceiling", _num1(ceil, "Ceiling"))
_register!("Round", (env, args) -> begin
    _arity("Round", args, 1, 2)
    x = _number(args[1], "Round")
    x === missing && return missing
    d = length(args) == 2 ? _int(args[2], "Round digits") : 0
    round(x; digits = d)
end)
_register!("Modulo", (env, args) -> begin
    _arity("Modulo", args, 2)
    a = _number(args[1], "Modulo"); b = _number(args[2], "Modulo")
    (a === missing || b === missing || b == 0) ? missing : mod(a, b)
end)
_register!("Pi", (env, args) -> (_arity("Pi", args, 0); Float64(π)))
_register!("ArcSinH", _num1(asinh, "ArcSinH"))
_register!("TanH", _num1(tanh, "TanH"))
_register!("Sin", _num1(sin, "Sin"))
_register!("Cos", _num1(cos, "Cos"))
_register!("Tan", _num1(tan, "Tan"))
_register!("SinH", _num1(sinh, "SinH"))
_register!("CosH", _num1(cosh, "CosH"))
_register!("ArcSin", _num1(x -> abs(x) > 1 ? NaN : asin(x), "ArcSin"))
_register!("ArcCos", _num1(x -> abs(x) > 1 ? NaN : acos(x), "ArcCos"))
_register!("ArcTan", _num1(atan, "ArcTan"))
_register!("Maximum", _nary(maximum, "Maximum"))
_register!("Minimum", _nary(minimum, "Minimum"))
_register!("Max", _nary(maximum, "Max"))
_register!("Min", _nary(minimum, "Min"))
_register!("Mean", _nary(mean, "Mean"))
_register!("Sum", _nary(sum, "Sum"))

# QingFeng row statistics: the first argument is the explicit missing-value policy
# (1 skips missing/non-finite observations, 0 propagates them). Separate names
# preserve the existing Mean/Sum formula semantics and serialize the policy.
for (name, reducer) in (("Row Mean", mean), ("Row Sum", sum),
        ("Row Minimum", minimum), ("Row Maximum", maximum),
        ("Row Median", median), ("Row Std Dev", std),
        ("Row N", length), ("Row N Missing", length))
    _register!(name, (env, args) -> begin
        length(args) >= 2 || throw(ArgumentError("$name expects a missing-value policy and numeric columns."))
        policy = _number(args[1], name)
        policy in (0, 1) || throw(ArgumentError("$name missing-value policy must be 0 or 1."))
        values = Float64[]
        for a in args[2:end]
            x = _number(a, name)
            (x === missing || !isfinite(x)) || push!(values, x)
        end
        absent = length(args)-1-length(values)
        name == "Row N" && return Float64(length(values))
        name == "Row N Missing" && return Float64(absent)
        (isempty(values) || policy == 0 && absent > 0 || name == "Row Std Dev" && length(values) < 2) && return missing
        _clean(Float64(reducer(values)))
    end)
end

# Missing values and row context --------------------------------------------------

_register!("Is Missing", (env, args) -> (_arity("Is Missing", args, 1); _bool(args[1] === missing)))
_register!("Empty", (env, args) -> (_arity("Empty", args, 0); missing))
_register!("Row", (env, args) -> (_arity("Row", args, 0); Float64(env.row)))
_register!("N Row", (env, args) -> (_arity("N Row", args, 0); Float64(n_rows(env.dt))))
_register!("N Rows", (env, args) -> (_arity("N Rows", args, 0); Float64(n_rows(env.dt))))

# Random (explicit RNG for reproducibility) -------------------------------------------

_register!("Random Uniform", (env, args) -> begin
    _arity("Random Uniform", args, 0, 2)
    lo = length(args) >= 1 ? _number(args[1], "Random Uniform") : 0.0
    hi = length(args) == 2 ? _number(args[2], "Random Uniform") : 1.0
    (lo === missing || hi === missing) && return missing
    lo + (hi - lo) * rand(env.rng)
end)
_register!("Random Normal", (env, args) -> begin
    _arity("Random Normal", args, 0, 2)
    mu = length(args) >= 1 ? _number(args[1], "Random Normal") : 0.0
    sd = length(args) == 2 ? _number(args[2], "Random Normal") : 1.0
    (mu === missing || sd === missing) && return missing
    mu + sd * randn(env.rng)
end)
_register!("Random Weibull", (env, args) -> begin
    _arity("Random Weibull", args, 1, 2)
    shape = _number(args[1], "Random Weibull")
    scale = length(args) == 2 ? _number(args[2], "Random Weibull") : 1.0
    (shape === missing || scale === missing) && return missing
    shape > 0 && scale > 0 || throw(ArgumentError("Random Weibull shape and scale must be positive."))
    scale * (-log(1 - rand(env.rng)))^(1 / shape)
end)

# The explicit parameter order is shown by the formula catalog. These analytic
# functions require no statistics-package dependency in the data layer.
for kind in ("Density", "Distribution", "Quantile")
    name = "Weibull " * kind
    _register!(name, (env, args) -> begin
        _arity(name, args, 2, 3)
        x = _number(args[1], name)
        shape = _number(args[2], name)
        scale = length(args) == 3 ? _number(args[3], name) : 1.0
        any(ismissing, (x, shape, scale)) && return missing
        shape > 0 && scale > 0 || throw(ArgumentError("$name shape and scale must be positive."))
        if kind == "Quantile"
            0 <= x <= 1 || throw(ArgumentError("$name probability must lie in [0, 1]."))
            return scale * (-log1p(-x))^(1 / shape)
        elseif kind == "Distribution"
            return x <= 0 ? 0.0 : -expm1(-(x / scale)^shape)
        else
            x < 0 && return 0.0
            x == 0 && return shape == 1 ? 1 / scale : shape > 1 ? 0.0 : Inf
            z = x / scale
            return exp(log(shape / scale) + (shape - 1) * log(z) - z^shape)
        end
    end)
end

_register!("SHASHTrans", (env, args) -> begin
    _arity("SHASHTrans", args, 5)
    x, gamma, delta, theta, sigma = [_number(v, "SHASHTrans") for v in args]
    any(ismissing, (x, gamma, delta, theta, sigma)) && return missing
    delta > 0 && sigma > 0 || throw(ArgumentError("SHASHTrans delta and sigma must be positive."))
    _clean(sinh(delta * asinh((x - theta) / sigma) - gamma))
end)

# Strings ------------------------------------------------------------------------

_char(x::Missing) = "."
_char(x::AbstractString) = String(x)
_char(x::Real) = (xf = Float64(x); isinteger(xf) && abs(xf) < 1e15) ? string(Int(xf)) : string(xf)
_char(x) = string(x)

_register!("Char", (env, args) -> begin
    _arity("Char", args, 1, 2)
    s = _char(args[1])
    length(args) == 2 ? first(s, _int(args[2], "Char width")) : s
end)
_register!("Num", (env, args) -> begin
    _arity("Num", args, 1)
    args[1] === missing && return missing
    args[1] isa Real && return Float64(args[1])
    v = tryparse(Float64, strip(_string(args[1], "Num")))
    v === nothing ? missing : v
end)
_register!("Word", (env, args) -> begin
    _arity("Word", args, 2, 3)
    k = _int(args[1], "Word index")
    args[2] === missing && return missing
    s = _string(args[2], "Word")
    delims = length(args) == 3 ? _string(args[3], "Word delimiters") : " "
    words = filter(!isempty, split(s, collect(delims)))
    n = length(words)
    k < 0 && (k = n + k + 1)
    1 <= k <= n ? String(words[k]) : ""
end)
_register!("Format", (env, args) -> begin
    _arity("Format", args, 2, 3)
    x = args[1]
    x === missing && return "."
    fmt = _string(args[2], "Format")
    if fmt == "Best"
        return _char(x)
    elseif fmt == "Fixed Dec"
        d = length(args) == 3 ? _int(args[3], "Format decimals") : 0
        return Printf.format(Printf.Format("%.$(d)f"), _number(x, "Format"))
    end
    throw(ArgumentError("Format \"$fmt\" is not supported yet (use \"Best\" or \"Fixed Dec\")."))
end)

"""
    list_formula_functions() -> Vector{String}

Names of every formula function and special form, in reference spelling.
"""
function list_formula_functions()
    specials = ["If", "IfMZ", "Match", "MatchMZ", "Summation", "Product", "Local", "Lag",
                "Col Mean", "Col Std Dev", "Col Min", "Col Max", "Col Sum", "Col N",
                "Col N Missing", "Col Quantile", "Col Standardize"]
    for s in specials
        _DISPLAY_NAMES[normalize_name(s)] = s
    end
    return sort(unique(vcat(collect(values(_DISPLAY_NAMES)), specials)))
end

"""
    lookup_formula_function(name::Symbol) -> Union{Function,Nothing}

The registered function for a normalized `name` (used by the script layer),
or `nothing` when no such function exists.
"""
lookup_formula_function(name::Symbol) = get(_FUNCTIONS, name, nothing)
