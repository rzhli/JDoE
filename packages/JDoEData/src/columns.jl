# ---------------------------------------------------------------------------
# Columns, modeling types and column properties (build plan §3.3)
# ---------------------------------------------------------------------------

"""
    ColumnProperty

Abstract supertype of column metadata: value labels, formulas, specification
limits, units, notes, value order and display helpers.
"""
abstract type ColumnProperty end

"""
    ValueLabels(labels::Dict)

Map from stored value to displayed label (*Value Labels* column property).
"""
struct ValueLabels <: ColumnProperty
    labels::Dict{String,String}
end
ValueLabels(pairs::AbstractDict) =
    ValueLabels(Dict{String,String}(string(k) => string(v) for (k, v) in pairs))

"""
    Formula(expr)

A stored formula. P0 keeps the expression tree only; evaluation is P1.
"""
struct Formula <: ColumnProperty
    expr::Any
end

"""
    SpecLimits(; lsl, usl, target)

Lower/upper specification limits and an optional target. Any field may be
`nothing`.
"""
struct SpecLimits <: ColumnProperty
    lsl::Union{Nothing,Float64}
    usl::Union{Nothing,Float64}
    target::Union{Nothing,Float64}
end
SpecLimits(; lsl = nothing, usl = nothing, target = nothing) =
    SpecLimits(_opt_float(lsl), _opt_float(usl), _opt_float(target))

_opt_float(::Nothing) = nothing
_opt_float(x::Real) = Float64(x)

"""
    Units(text)

Measurement units, e.g. `"°C"`.
"""
struct Units <: ColumnProperty
    text::String
end
Units(s::AbstractString) = Units(String(s))

"""
    Notes(text)

Free-form analyst notes attached to a column.
"""
struct Notes <: ColumnProperty
    text::String
end
Notes(s::AbstractString) = Notes(String(s))

"""
    ValueOrder(order)

Explicit value ordering (*Value Order*), used by ordinal and nominal columns
in plots and tables.
"""
struct ValueOrder <: ColumnProperty
    order::Vector{String}
end
ValueOrder(xs::AbstractVector) = ValueOrder(string.(xs))

"""
    ValueColors(colors)

Map from value to CSS-style color string.
"""
struct ValueColors <: ColumnProperty
    colors::Dict{String,String}
end

"""
    Coding(low, high)

*Coding* column property: the values `low` and `high` map to -1 and +1 when
the column enters a model as a continuous effect.
"""
struct Coding <: ColumnProperty
    low::Float64
    high::Float64
    function Coding(low::Real, high::Real)
        (isfinite(low) && isfinite(high) && low < high) ||
            throw(ArgumentError("Coding needs finite low < high, got ($low, $high)."))
        return new(Float64(low), Float64(high))
    end
end

const DESIGN_ROLES = ("Continuous", "Discrete Numeric", "Categorical", "Blocking", "Covariate",
                      "Mixture", "Constant", "Uncontrolled", "Random Block", "Signal", "Noise")

"""
    DesignRole(role)

*Design Role* column property; `role` is one of `DESIGN_ROLES`.
"""
struct DesignRole <: ColumnProperty
    role::String
    function DesignRole(role::AbstractString)
        role in DESIGN_ROLES || throw(ArgumentError(
            "Unknown design role \"$role\"; expected one of " * join(DESIGN_ROLES, ", ") * "."))
        return new(String(role))
    end
end

const RESPONSE_GOALS = ("Maximize", "Match Target", "Minimize", "None")

"""
    ResponseLimits(; goal, lower, middle, upper, importance)

*Response Limits* column property: the desirability goal and the lower,
middle and upper response values with an importance weight. Absent values
are `nothing`.
"""
struct ResponseLimits <: ColumnProperty
    goal::String
    lower::Union{Nothing,Float64}
    middle::Union{Nothing,Float64}
    upper::Union{Nothing,Float64}
    importance::Union{Nothing,Float64}
    low_d::Union{Nothing,Float64}
    mid_d::Union{Nothing,Float64}
    high_d::Union{Nothing,Float64}
end
ResponseLimits(goal::String, lower, middle, upper, importance) =
    ResponseLimits(goal, lower, middle, upper, importance, nothing, nothing, nothing)
function ResponseLimits(; goal::AbstractString = "Maximize", lower = nothing, middle = nothing,
                        upper = nothing, importance = nothing,
                        low_d = nothing, mid_d = nothing, high_d = nothing)
    goal in RESPONSE_GOALS || throw(ArgumentError(
        "Unknown response goal \"$goal\"; expected one of " * join(RESPONSE_GOALS, ", ") * "."))
    lo, mi, up, im = _opt_float(lower), _opt_float(middle), _opt_float(upper), _opt_float(importance)
    ld, md, hd = _opt_float(low_d), _opt_float(mid_d), _opt_float(high_d)
    all(v -> v === nothing || isfinite(v), (lo, mi, up, im, ld, md, hd)) ||
        throw(ArgumentError("Response limits must be finite numbers."))
    present = [v for v in (lo, mi, up) if v !== nothing]
    issorted(present) || throw(ArgumentError("Response limits must satisfy lower <= middle <= upper."))
    im === nothing || im >= 0 || throw(ArgumentError("Importance cannot be negative."))
    all(v -> v === nothing || (0.0 <= v <= 1.0), (ld, md, hd)) ||
        throw(ArgumentError("Desirability control heights must lie in [0, 1]."))
    return ResponseLimits(String(goal), lo, mi, up, im, ld, md, hd)
end

# ---------------------------------------------------------------------------

const MODELING_TYPES = (:Continuous, :Nominal, :Ordinal)
const DATA_TYPES = (:Numeric, :Character, :RowState, :Expression)

"""
    Column(name, data; modeling_type = nothing, data_type = nothing,
           properties = ColumnProperty[])

One data-table column. When `modeling_type` is omitted it is inferred: real
non-boolean data is `:Continuous`, everything else `:Nominal`.
"""
struct Column
    name::String
    data::AbstractVector
    modeling_type::Symbol
    data_type::Symbol
    properties::Vector{ColumnProperty}
end

function Column(name::AbstractString, data::AbstractVector;
                modeling_type::Union{Nothing,Symbol} = nothing,
                data_type::Union{Nothing,Symbol} = nothing,
                properties::AbstractVector{<:ColumnProperty} = ColumnProperty[])
    dt = data_type === nothing ? infer_data_type(data) : data_type
    dt in DATA_TYPES ||
        throw(ArgumentError("Unknown data type $(dt); expected one of $(DATA_TYPES)."))
    mt = modeling_type === nothing ? infer_modeling_type(data, dt) : modeling_type
    mt in MODELING_TYPES ||
        throw(ArgumentError("Unknown modeling type $(mt); expected one of $(MODELING_TYPES)."))
    return Column(String(name), data, mt, dt, ColumnProperty[properties...])
end

data_type(c::Column) = c.data_type
modeling_type(c::Column) = c.modeling_type

"""
    infer_data_type(data) -> Symbol

`:Numeric` for numeric storage, `:Character` for strings, `:RowState` for
`Symbol` columns (row-state columns) and `:Character` as the fallback.
"""
function infer_data_type(data::AbstractVector)
    T = nonmissingtype(eltype(data))
    T === Union{} && return :Character
    T <: Bool && return :Numeric
    T <: Real && return :Numeric
    T <: Symbol && return :RowState
    return :Character
end

function infer_modeling_type(data::AbstractVector, dt::Symbol)
    dt === :Numeric || return :Nominal
    T = nonmissingtype(eltype(data))
    T <: Real && !(T <: Bool) && return :Continuous
    return :Nominal
end

"""
    column_kind(column) -> Symbol

Legacy display classification kept for front ends: `:continuous`, `:categorical`
or `:empty`.
"""
function column_kind(c::Column)
    c.data_type === :Numeric ||
        return all(ismissing, c.data) ? :empty : :categorical
    values = collect(skipmissing(c.data))
    isempty(values) && return :empty
    return eltype(values) <: Bool ? :categorical : :continuous
end
column_kind(col::AbstractVector) = column_kind(Column("x", col))

# Property helpers -----------------------------------------------------------

"""
    set_property(column, prop) -> Column

Return a copy of `column` with `prop` replacing any property of the same type.
"""
function set_property(c::Column, prop::ColumnProperty)
    props = ColumnProperty[p for p in c.properties if !(typeof(p) === typeof(prop))]
    push!(props, prop)
    return Column(c.name, c.data, c.modeling_type, c.data_type, props)
end

"""
    get_property(column, T) -> Union{T,Nothing}

First property of type `T`, or `nothing`.
"""
function get_property(c::Column, ::Type{T}) where {T<:ColumnProperty}
    for p in c.properties
        p isa T && return p
    end
    return nothing
end

has_property(c::Column, ::Type{T}) where {T<:ColumnProperty} =
    get_property(c, T) !== nothing
