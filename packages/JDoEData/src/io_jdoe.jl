# ---------------------------------------------------------------------------
# Native table format: `.jdoe`
#
# A `.jdoe` file is an Apache Arrow IPC file. The design borrows the one idea
# worth borrowing from closed-source statistics packages — a single
# self-describing file holding column data *and* every piece of table/column
# metadata — but encodes it in an open standard, so any Arrow reader (Python,
# R, DuckDB, ...) can open the data if the extension is renamed.
#
# Layout:
#   schema metadata   jdoe.format_version, jdoe.writer, jdoe.table_name,
#                     jdoe.table_variables (JSON), jdoe.table_scripts (JSON),
#                     jdoe.metadata (JSON)
#   column metadata   jdoe.modeling_type, jdoe.data_type,
#                     jdoe.properties (JSON array of column properties)
#
# `jdoe.format_version` is written from day one and checked on load so the
# format can evolve without silently misreading old or new files.
# ---------------------------------------------------------------------------

"""
    JDOE_FORMAT_VERSION

Version of the `.jdoe` on-disk layout written by this package. Files with a
different version are rejected on load rather than guessed at.
"""
const JDOE_FORMAT_VERSION = "1"

"""
    JDOE_EXTENSION

File extension of the native table format.
"""
const JDOE_EXTENSION = ".jdoe"

const _META_VERSION    = "jdoe.format_version"
const _META_WRITER     = "jdoe.writer"
const _META_NAME       = "jdoe.table_name"
const _META_VARIABLES  = "jdoe.table_variables"
const _META_SCRIPTS    = "jdoe.table_scripts"
const _META_METADATA   = "jdoe.metadata"
const _META_ROWSTATES  = "jdoe.row_states"      # optional; absent = all default
const _COL_MODELING    = "jdoe.modeling_type"
const _COL_DATATYPE    = "jdoe.data_type"
const _COL_PROPERTIES  = "jdoe.properties"

# ---------------------------------------------------------------------------
# Column property <-> JSON-friendly Dict
#
# Every property is encoded as a Dict with a "type" discriminator. Unknown
# types fail closed on load: silently dropping metadata is worse than an error.
# ---------------------------------------------------------------------------

_stringdict(d) = Dict{String,String}(string(k) => string(v) for (k, v) in d)

property_to_dict(p::ValueLabels) =
    Dict{String,Any}("type" => "ValueLabels", "labels" => p.labels)
property_to_dict(p::Formula) =
    Dict{String,Any}("type" => "Formula",
                     "source" => p.expr isa AbstractString ? String(p.expr) : string(p.expr))
property_to_dict(p::SpecLimits) =
    Dict{String,Any}("type" => "SpecLimits", "lsl" => p.lsl, "usl" => p.usl,
                     "target" => p.target)
property_to_dict(p::Units) = Dict{String,Any}("type" => "Units", "text" => p.text)
property_to_dict(p::Notes) = Dict{String,Any}("type" => "Notes", "text" => p.text)
property_to_dict(p::ValueOrder) =
    Dict{String,Any}("type" => "ValueOrder", "order" => p.order)
property_to_dict(p::ValueColors) =
    Dict{String,Any}("type" => "ValueColors", "colors" => p.colors)
property_to_dict(p::Coding) = Dict{String,Any}("type" => "Coding", "low" => p.low, "high" => p.high)
property_to_dict(p::DesignRole) = Dict{String,Any}("type" => "DesignRole", "role" => p.role)
function property_to_dict(p::ResponseLimits)
    d = Dict{String,Any}("type" => "ResponseLimits", "goal" => p.goal, "lower" => p.lower, "middle" => p.middle,
                         "upper" => p.upper, "importance" => p.importance)
    p.low_d === nothing || (d["low_d"] = p.low_d)
    p.mid_d === nothing || (d["mid_d"] = p.mid_d)
    p.high_d === nothing || (d["high_d"] = p.high_d)
    return d
end
property_to_dict(p::ColumnProperty) =
    throw(ArgumentError("Column property $(typeof(p)) has no .jdoe encoding yet."))

function property_from_dict(d::AbstractDict)
    haskey(d, "type") ||
        throw(ArgumentError("Column property record is missing its \"type\" field."))
    t = string(d["type"])
    if t == "ValueLabels"
        return ValueLabels(_stringdict(d["labels"]))
    elseif t == "Formula"
        # Stored as source text; evaluation is a separate step.
        return Formula(String(d["source"]))
    elseif t == "SpecLimits"
        return SpecLimits(lsl = get(d, "lsl", nothing), usl = get(d, "usl", nothing),
                          target = get(d, "target", nothing))
    elseif t == "Units"
        return Units(String(d["text"]))
    elseif t == "Notes"
        return Notes(String(d["text"]))
    elseif t == "ValueOrder"
        return ValueOrder(string.(d["order"]))
    elseif t == "ValueColors"
        return ValueColors(_stringdict(d["colors"]))
    elseif t == "Coding"
        return Coding(d["low"], d["high"])
    elseif t == "DesignRole"
        return DesignRole(String(d["role"]))
    elseif t == "ResponseLimits"
        return ResponseLimits(goal = String(d["goal"]), lower = get(d, "lower", nothing),
                              middle = get(d, "middle", nothing), upper = get(d, "upper", nothing),
                              importance = get(d, "importance", nothing),
                              low_d = get(d, "low_d", nothing), mid_d = get(d, "mid_d", nothing),
                              high_d = get(d, "high_d", nothing))
    end
    throw(ArgumentError("Unknown column property type \"$t\" in .jdoe file."))
end

_json_clean(x::AbstractFloat) = isfinite(x) ? x : nothing
_json_clean(d::AbstractDict) = Dict{String,Any}(string(k) => _json_clean(v) for (k, v) in d)
_json_clean(v::AbstractVector) = Any[_json_clean(x) for x in v]
_json_clean(x) = x

_encode_properties(props::AbstractVector{<:ColumnProperty}) =
    JSON.json([_json_clean(property_to_dict(p)) for p in props])

function _decode_properties(s::AbstractString)
    raw = JSON.parse(s)
    raw isa AbstractVector ||
        throw(ArgumentError("jdoe.properties must be a JSON array."))
    return ColumnProperty[property_from_dict(d) for d in raw]
end

# Zero-copy Arrow table adapter using a non-specialized Tables.Schema{nothing,nothing}
# so Arrow.write does not recompile per unique column-name tuple or copy column data.
struct _ArrowTable <: Arrow.Tables.AbstractColumns
    names::Vector{Symbol}
    cols::Vector{AbstractVector}
end
Arrow.Tables.istable(::Type{_ArrowTable}) = true
Arrow.Tables.columnaccess(::Type{_ArrowTable}) = true
Arrow.Tables.columns(x::_ArrowTable) = x
Arrow.Tables.columnnames(x::_ArrowTable) = getfield(x, :names)
Arrow.Tables.schema(x::_ArrowTable) =
    Arrow.Tables.Schema{nothing,nothing}(getfield(x, :names), Type[eltype(c) for c in getfield(x, :cols)])
Arrow.Tables.getcolumn(x::_ArrowTable, i::Int) = getfield(x, :cols)[i]
Arrow.Tables.getcolumn(x::_ArrowTable, nm::Symbol) =
    getfield(x, :cols)[findfirst(==(nm), getfield(x, :names))]

function _arrow_table(dt::DataTable)
    n = length(dt.columns)
    names = Vector{Symbol}(undef, n)
    cols = Vector{AbstractVector}(undef, n)
    @inbounds for j in 1:n
        c = dt.columns[j]
        names[j] = Symbol(c.name)
        cols[j] = c.data
    end
    return _ArrowTable(names, cols)
end

# ---------------------------------------------------------------------------
# Save
# ---------------------------------------------------------------------------

"""
    save_table(dt, path) -> String

Write `dt` as a `.jdoe` file and return the path actually written. When `path`
has no extension, `.jdoe` is appended. Column data, modeling types, data
types, column properties, table variables, table scripts and table metadata
all round-trip through [`load_table`](@ref).
"""
function save_table(dt::DataTable, path::AbstractString)
    n_cols(dt) > 0 ||
        throw(ArgumentError("Cannot save a table with no columns: $(dt.name)."))
    p = String(strip(path))
    isempty(p) && throw(ArgumentError("The file path is empty."))
    isempty(splitext(p)[2]) && (p *= JDOE_EXTENSION)

    schema_meta = [
        _META_VERSION   => JDOE_FORMAT_VERSION,
        _META_WRITER    => "JDoEData " * string(pkgversion(@__MODULE__)),
        _META_NAME      => dt.name,
        _META_VARIABLES => JSON.json(_json_clean(dt.table_variables)),
        _META_SCRIPTS   => JSON.json([Dict("name" => s.name, "source" => s.source)
                                      for s in dt.table_scripts]),
        _META_METADATA  => JSON.json(_json_clean(dt.metadata)),
    ]
    is_default(dt.row_states) ||
        push!(schema_meta, _META_ROWSTATES => JSON.json(_encode_row_states(dt.row_states)))
    col_meta = Dict{Symbol,Vector{Pair{String,String}}}(
        Symbol(c.name) => [
            _COL_MODELING   => String(c.modeling_type),
            _COL_DATATYPE   => String(c.data_type),
            _COL_PROPERTIES => _encode_properties(c.properties),
        ] for c in dt.columns)

    Arrow.write(p, _arrow_table(dt); metadata = schema_meta, colmetadata = col_meta,
        compress = get(dt.metadata, "compress", false) ? :zstd : nothing)
    return p
end

# ---------------------------------------------------------------------------
# Load
# ---------------------------------------------------------------------------

"""
    load_table(path) -> DataTable

Read a `.jdoe` file written by [`save_table`](@ref). Throws `ArgumentError`
when the file is missing, is a plain Arrow file without JDoE metadata, or was
written with an unsupported format version.
"""
function load_table(path::AbstractString)
    p = String(strip(path))
    isempty(p) && throw(ArgumentError("The file path is empty."))
    isfile(p) || throw(ArgumentError("File not found: $p"))

    # Read bytes eagerly so Arrow.Table does not keep an OS mmap lock on the file
    # (which prevents saving back to the same .jdoe path on Windows).
    t = Arrow.Table(read(p))
    meta = Arrow.getmetadata(t)
    (meta === nothing || !haskey(meta, _META_VERSION)) &&
        throw(ArgumentError("Not a .jdoe table (no $(_META_VERSION) metadata): $p"))
    version = meta[_META_VERSION]
    version == JDOE_FORMAT_VERSION ||
        throw(ArgumentError("Unsupported .jdoe format version $(version) " *
                            "(this build reads version $(JDOE_FORMAT_VERSION)): $p"))

    columns = Column[]
    for name in Arrow.Tables.columnnames(t)
        col = getproperty(t, name)
        data = collect(col)
        cm = Arrow.getmetadata(col)
        if cm === nothing
            push!(columns, Column(String(name), data))
            continue
        end
        mt = haskey(cm, _COL_MODELING) ? Symbol(cm[_COL_MODELING]) : nothing
        dtype = haskey(cm, _COL_DATATYPE) ? Symbol(cm[_COL_DATATYPE]) : nothing
        props = haskey(cm, _COL_PROPERTIES) ? _decode_properties(cm[_COL_PROPERTIES]) :
                ColumnProperty[]
        push!(columns, Column(String(name), data; modeling_type = mt,
                              data_type = dtype, properties = props))
    end

    name = get(meta, _META_NAME, splitext(basename(p))[1])
    variables = _json_object(get(meta, _META_VARIABLES, "{}"))
    scripts = TableScript[TableScript(String(s["name"]), String(s["source"]))
                          for s in JSON.parse(get(meta, _META_SCRIPTS, "[]"))]
    metadata = _json_object(get(meta, _META_METADATA, "{}"))
    nrows = isempty(columns) ? 0 : length(columns[1].data)
    rs = haskey(meta, _META_ROWSTATES) ?
         _decode_row_states(_json_object(meta[_META_ROWSTATES]), nrows) : nothing

    return DataTable(name; columns = columns, table_variables = variables,
                     table_scripts = scripts, metadata = metadata, row_states = rs)
end

function _json_object(s::AbstractString)
    raw = JSON.parse(s)
    raw isa AbstractDict || throw(ArgumentError("Expected a JSON object."))
    return Dict{String,Any}(string(k) => v for (k, v) in raw)
end
