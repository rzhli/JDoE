# A native dictionary with public vector fields for jlrs. Rust reads these
# arrays directly without depending on Julia Dict's private hash-table layout.
struct _UncheckedDesktopObject end

struct DesktopObject <: AbstractDict{String,Any}
    names::Vector{String}
    values::Vector{Any}
    function DesktopObject(names::Vector{String}, values::Vector{Any})
        length(names) == length(values) || throw(ArgumentError("Mismatched record fields."))
        length(unique(names)) == length(names) || throw(ArgumentError("Duplicate record fields."))
        new(names, values)
    end
    DesktopObject(::_UncheckedDesktopObject, names::Vector{String}, values::Vector{Any}) =
        new(names, values)
end
Base.length(value::DesktopObject) = length(value.names)
Base.haskey(value::DesktopObject, name) = name in value.names
Base.keys(value::DesktopObject) = value.names
Base.values(value::DesktopObject) = value.values
function Base.getindex(value::DesktopObject, name)
    index = findfirst(==(name), value.names)
    index === nothing && throw(KeyError(name))
    return value.values[index]
end
function Base.get(value::DesktopObject, name, default)
    index = findfirst(==(name), value.names)
    return index === nothing ? default : value.values[index]
end
Base.iterate(value::DesktopObject, index::Int = 1) = index > length(value) ? nothing :
    (value.names[index] => value.values[index], index + 1)

_desktop_native(value::Union{Nothing,Bool,Int64,UInt64,Float64,String}) = value
_desktop_native(value::AbstractString) = String(value)
_desktop_native(value::Signed) = Int64(value)
_desktop_native(value::Unsigned) = UInt64(value)
_desktop_native(value::AbstractFloat) = Float64(value)
_desktop_native(value::Missing) = nothing
function _desktop_native(value::Dict{String,Any})
    n = length(value)
    names = Vector{String}(undef, n)
    fields = Vector{Any}(undef, n)
    i = 0
    @inbounds for (name, field) in value
        i += 1
        names[i] = name
        fields[i] = _desktop_native(field)
    end
    # Dict{String,Any} keys are already unique Strings; skip redundant Set allocation.
    return DesktopObject(_UncheckedDesktopObject(), names, fields)
end
function _desktop_native(value::AbstractDict)
    n = length(value)
    names = Vector{String}(undef, n)
    fields = Vector{Any}(undef, n)
    i = 0
    @inbounds for (name, field) in value
        i += 1
        names[i] = String(name)
        fields[i] = _desktop_native(field)
    end
    return DesktopObject(names, fields)
end
function _desktop_native(value::AbstractVector)
    # Views, ranges, BitVectors and isbits-union arrays need a concrete layout
    # supported by jlrs; ordinary primitive vectors can pass through directly.
    if eltype(value) in (Bool, Int64, UInt64, Float64, String)
        return value isa Vector ? value : collect(value)
    end
    n = length(value)
    out = Vector{Any}(undef, n)
    @inbounds for i in eachindex(value)
        out[i] = _desktop_native(value[i])
    end
    return out
end
function _desktop_native(value::AbstractMatrix)
    m = size(value, 1)
    out = Vector{Any}(undef, m)
    @inbounds for i in 1:m
        out[i] = _desktop_native(vec(value[i, :]))
    end
    return out
end
function _desktop_native(value::Tuple)
    n = length(value)
    out = Vector{Any}(undef, n)
    @inbounds for i in 1:n
        out[i] = _desktop_native(value[i])
    end
    return out
end
_desktop_native(value) = throw(ArgumentError("Unsupported desktop value: $(typeof(value))."))
