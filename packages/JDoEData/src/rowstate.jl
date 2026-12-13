# ---------------------------------------------------------------------------
# Row state (spec v2 §0.4 / §3)
#
# The reference implementation treats row state as a per-row *value* that
# scripts read (`Row State( i )`), test (`Selected( Row State() )`,
# `Color Of( Row State() )`) and assign (`Row State( r ) = Labeled State( 1 )`).
# `RowStates` holds the four flags plus color and marker slots. Color and
# marker are stored and round-tripped now so observed `Color Of`/`Marker Of`
# usage has a home; graphics will act on them later.
# ---------------------------------------------------------------------------

"""
    RowStates(n)

Per-row state for an `n`-row table: `selected`, `excluded`, `hidden`,
`labeled` (`BitVector`s, all `false`) and `color`, `marker` (`UInt8`, `0` =
default). Selecting rows never creates a table; table-producing operations
consume the selection (see [`subset_table`](@ref)).
"""
mutable struct RowStates
    selected::BitVector
    excluded::BitVector
    hidden::BitVector
    labeled::BitVector
    color::Vector{UInt8}
    marker::Vector{UInt8}
end

RowStates(n::Integer) = RowStates(falses(n), falses(n), falses(n), falses(n),
                                  zeros(UInt8, n), zeros(UInt8, n))

Base.length(rs::RowStates) = length(rs.selected)

Base.copy(rs::RowStates) = RowStates(copy(rs.selected), copy(rs.excluded),
                                     copy(rs.hidden), copy(rs.labeled),
                                     copy(rs.color), copy(rs.marker))

Base.:(==)(a::RowStates, b::RowStates) =
    a.selected == b.selected && a.excluded == b.excluded && a.hidden == b.hidden &&
    a.labeled == b.labeled && a.color == b.color && a.marker == b.marker

"""
    is_default(rs::RowStates) -> Bool

`true` when no row carries any state (nothing to persist).
"""
is_default(rs::RowStates) =
    !any(rs.selected) && !any(rs.excluded) && !any(rs.hidden) && !any(rs.labeled) &&
    all(iszero, rs.color) && all(iszero, rs.marker)

# Grow (new rows get default state) or shrink to `n` rows.
function _resize!(rs::RowStates, n::Integer)
    m = length(rs)
    n == m && return rs
    for f in (:selected, :excluded, :hidden, :labeled)
        v = getfield(rs, f)
        setfield!(rs, f, n > m ? vcat(v, falses(n - m)) : v[1:n])
    end
    for f in (:color, :marker)
        v = getfield(rs, f)
        setfield!(rs, f, n > m ? vcat(v, zeros(UInt8, n - m)) : v[1:n])
    end
    return rs
end

# Reorder every field by `perm` (a permutation of 1:n).
function _permute!(rs::RowStates, perm::AbstractVector{<:Integer})
    for f in (:selected, :excluded, :hidden, :labeled, :color, :marker)
        setfield!(rs, f, getfield(rs, f)[perm])
    end
    return rs
end

# Row state <-> JSON-friendly Dict (sparse: only non-default entries)
function _encode_row_states(rs::RowStates)
    d = Dict{String,Any}()
    for f in (:selected, :excluded, :hidden, :labeled)
        idx = findall(getfield(rs, f))
        isempty(idx) || (d[String(f)] = idx)
    end
    for f in (:color, :marker)
        v = getfield(rs, f)
        nz = Dict{String,Int}(string(i) => Int(v[i]) for i in eachindex(v) if v[i] != 0)
        isempty(nz) || (d[String(f)] = nz)
    end
    return d
end

function _decode_row_states(d::AbstractDict, n::Integer)
    rs = RowStates(n)
    for f in (:selected, :excluded, :hidden, :labeled)
        haskey(d, String(f)) || continue
        for i in d[String(f)]
            1 <= i <= n || throw(ArgumentError("Row state index $i outside 1:$n."))
            getfield(rs, f)[Int(i)] = true
        end
    end
    for f in (:color, :marker)
        haskey(d, String(f)) || continue
        for (k, v) in d[String(f)]
            i = parse(Int, string(k))
            1 <= i <= n || throw(ArgumentError("Row state index $i outside 1:$n."))
            getfield(rs, f)[i] = UInt8(v)
        end
    end
    return rs
end
