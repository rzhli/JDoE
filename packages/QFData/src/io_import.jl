# ---------------------------------------------------------------------------
# Text import options
#
# Modeled on the Text Import dialog whose option vocabulary was read from the
# reference string table (Resources/JMP-en.xstr): End Of Field, End Of Line,
# Strip Quotes, Labels ("Table Contains Column Headers"), Column Names Start,
# Data Starts, Lines To Read. The recorded script form mirrors the
# `Export Settings( End Of Field( Comma ), ... )` shape seen in
# Samples/Scripts/Python/dt2pandas.jsl.
#
# Deliberately not implemented yet (documented, not dead fields):
#   * Year Rule (two-digit years)       -> date handling arrives with formulas
#   * End Of Field = None (fixed width) -> raises ArgumentError
#   * Charset other than UTF-8          -> raises ArgumentError
#   * Scan Whole File / 5-second scan   -> CSV.jl always types from a sample
#
# CSV.jl detects CR, LF and CRLF line endings itself and has no record
# separator option, so Semicolon / Other end-of-line selections are handled by
# a byte-level pre-pass that rewrites the separator to '\n'. Both the custom
# separator and any physical newline then terminate a record — exactly the
# dual-terminator layout observed in Samples/Import Data/EOL_semicolon.txt.
# ---------------------------------------------------------------------------

const END_OF_FIELD_CHOICES = (:auto, :tab, :comma, :space, :spaces, :semicolon, :other, :none)
const END_OF_LINE_CHOICES  = (:auto, :crlf, :cr, :lf, :semicolon, :other)

"""
    TextImportOptions(; kwargs...)

Explicit settings for [`read_table`](@ref). Field names follow the Text
Import dialog so a session can be recorded and replayed.

| keyword               | default  | meaning                                                      |
|-----------------------|----------|--------------------------------------------------------------|
| `labels`              | `true`   | table contains column headers                                |
| `column_names_start`  | `1`      | line holding the column names (when `labels`)                |
| `data_starts`         | `0`      | first data line; `0` = line after the names, or 1 if no names|
| `column_names`        | `[]`     | explicit names when `labels = false`                         |
| `end_of_field`        | `:auto`  | `:tab :comma :space :spaces :semicolon :other` (`:spaces` = runs of spaces) |
| `end_of_field_other`  | `nothing`| the delimiter when `end_of_field = :other`                   |
| `end_of_line`         | `:auto`  | `:crlf :cr :lf :semicolon :other`                            |
| `end_of_line_other`   | `nothing`| the record separator when `end_of_line = :other`             |
| `strip_quotes`        | `true`   | strip enclosing quotation marks                              |
| `lines_to_read`       | `0`      | `0` = all                                                    |
| `footer_skip`         | `0`      | trailing lines to ignore (QingFeng addition; not a dialog option)|
| `missing_strings`     | `[]`     | extra tokens read as missing, besides an empty field         |
| `normalize_names`     | `true`   | make column names valid identifiers                          |
| `charset`             | `:utf8`  | only UTF-8 is supported                                      |

Validation follows the dialog's own rule: data must start after the column
headers.
"""
struct TextImportOptions
    labels::Bool
    column_names_start::Int
    data_starts::Int
    column_names::Vector{String}
    end_of_field::Symbol
    end_of_field_other::Union{Nothing,Char}
    end_of_line::Symbol
    end_of_line_other::Union{Nothing,Char}
    strip_quotes::Bool
    lines_to_read::Int
    footer_skip::Int
    missing_strings::Vector{String}
    normalize_names::Bool
    charset::Symbol
end

function TextImportOptions(; labels::Bool = true, column_names_start::Integer = 1,
                           data_starts::Integer = 0,
                           column_names::AbstractVector = String[],
                           end_of_field::Symbol = :auto,
                           end_of_field_other::Union{Nothing,AbstractChar,AbstractString} = nothing,
                           end_of_line::Symbol = :auto,
                           end_of_line_other::Union{Nothing,AbstractChar,AbstractString} = nothing,
                           strip_quotes::Bool = true, lines_to_read::Integer = 0,
                           footer_skip::Integer = 0,
                           missing_strings::AbstractVector = String[],
                           normalize_names::Bool = true, charset::Symbol = :utf8)
    end_of_field in END_OF_FIELD_CHOICES ||
        throw(ArgumentError("end_of_field must be one of $(END_OF_FIELD_CHOICES); got :$end_of_field."))
    end_of_field === :none &&
        throw(ArgumentError("Fixed-width import (end_of_field = :none) is not implemented yet."))
    end_of_line in END_OF_LINE_CHOICES ||
        throw(ArgumentError("end_of_line must be one of $(END_OF_LINE_CHOICES); got :$end_of_line."))
    charset === :utf8 ||
        throw(ArgumentError("Only charset = :utf8 is supported yet; got :$charset."))
    column_names_start >= 1 ||
        throw(ArgumentError("column_names_start must be >= 1; got $column_names_start."))
    data_starts >= 0 || throw(ArgumentError("data_starts must be >= 0; got $data_starts."))
    if labels && data_starts != 0 && data_starts <= column_names_start
        # The dialog's own message: "Data must start after the column headers."
        throw(ArgumentError("Data must start after the column headers: data_starts = " *
                            "$data_starts, column_names_start = $column_names_start."))
    end
    lines_to_read >= 0 || throw(ArgumentError("lines_to_read must be >= 0."))
    footer_skip >= 0 || throw(ArgumentError("footer_skip must be >= 0."))
    eof_other = _single_char(end_of_field_other, "end_of_field_other")
    eol_other = _single_char(end_of_line_other, "end_of_line_other")
    end_of_field === :other && eof_other === nothing &&
        throw(ArgumentError("end_of_field = :other requires end_of_field_other."))
    end_of_line === :other && eol_other === nothing &&
        throw(ArgumentError("end_of_line = :other requires end_of_line_other."))
    labels && !isempty(column_names) &&
        throw(ArgumentError("column_names is only used when labels = false."))
    return TextImportOptions(labels, Int(column_names_start), Int(data_starts),
                             String.(column_names), end_of_field, eof_other,
                             end_of_line, eol_other, strip_quotes, Int(lines_to_read),
                             Int(footer_skip), String.(missing_strings),
                             normalize_names, charset)
end

_single_char(::Nothing, _) = nothing
_single_char(c::AbstractChar, _) = Char(c)
function _single_char(s::AbstractString, what)
    length(s) == 1 || throw(ArgumentError("$what must be a single character; got $(repr(s))."))
    return first(s)
end

"""
    resolved_data_starts(opts) -> Int

The data line implied by `opts` when `data_starts` is left at `0`.
"""
resolved_data_starts(o::TextImportOptions) =
    o.data_starts > 0 ? o.data_starts : (o.labels ? o.column_names_start + 1 : 1)

# ---------------------------------------------------------------------------
# Mapping to CSV.jl
# ---------------------------------------------------------------------------

const _FIELD_DELIMS = Dict(:tab => '\t', :comma => ',', :space => ' ', :spaces => ' ',
                           :semicolon => ';')
const _LINE_SEPARATORS = Dict(:semicolon => UInt8(';'))

function _field_delim(o::TextImportOptions)
    o.end_of_field === :auto && return nothing
    o.end_of_field === :other && return o.end_of_field_other
    return _FIELD_DELIMS[o.end_of_field]
end

# CSV.jl detects CR / LF / CRLF itself; only custom separators need rewriting.
function _record_separator(o::TextImportOptions)
    o.end_of_line === :other && return UInt8(o.end_of_line_other)
    return get(_LINE_SEPARATORS, o.end_of_line, nothing)
end

function _rewrite_separator(bytes::Vector{UInt8}, sep::UInt8)
    out = copy(bytes)
    @inbounds for i in eachindex(out)
        out[i] == sep && (out[i] = UInt8('\n'))
    end
    return out
end

function _csv_kwargs(o::TextImportOptions)
    kw = Dict{Symbol,Any}(
        :normalizenames => o.normalize_names,
        :quoted => o.strip_quotes,
        :footerskip => o.footer_skip,
    )
    if o.labels
        kw[:header] = o.column_names_start
        o.data_starts > 0 && (kw[:skipto] = o.data_starts)
    else
        kw[:header] = isempty(o.column_names) ? false : o.column_names
        o.data_starts > 1 && (kw[:skipto] = o.data_starts)
    end
    delim = _field_delim(o)
    delim === nothing || (kw[:delim] = delim)
    o.end_of_field === :spaces && (kw[:ignorerepeated] = true)
    o.lines_to_read > 0 && (kw[:limit] = o.lines_to_read)
    isempty(o.missing_strings) || (kw[:missingstring] = vcat([""], o.missing_strings))
    return kw
end

"""
    read_table(path, opts::TextImportOptions) -> DataTable

Read a delimited text file with explicit import settings. The table is named
after the file; `metadata["source_path"]` records the file and
`metadata["import_settings"]` the script form of `opts` (see
[`import_settings_script`](@ref)), so the import can be replayed.
"""
function read_table(path::AbstractString, opts::TextImportOptions)
    p = String(strip(path))
    isempty(p) && throw(ArgumentError("The file path is empty."))
    isfile(p) || throw(ArgumentError("File not found: $p"))
    lowercase(splitext(p)[2]) == ".jmp" &&
        throw(ArgumentError("Text import options do not apply to JMP tables; use read_jmp(path)."))

    kw = _csv_kwargs(opts)
    sep = _record_separator(opts)
    df = if sep === nothing
        DataFrame(CSV.File(p; kw...))
    else
        DataFrame(CSV.File(IOBuffer(_rewrite_separator(read(p), sep)); kw...))
    end

    name = splitext(basename(p))[1]
    dt = from_dataframe(df; name = isempty(name) ? "Untitled" : name)
    dt.metadata["source_path"] = p
    dt.metadata["import_settings"] = import_settings_script(opts)
    return dt
end

# ---------------------------------------------------------------------------
# Script form
# ---------------------------------------------------------------------------

const _FIELD_NAMES = Dict(:tab => "Tab", :comma => "Comma", :space => "Space",
                          :spaces => "Spaces", :semicolon => "Semicolon", :other => "Other")
const _LINE_NAMES  = Dict(:crlf => "CRLF", :cr => "CR", :lf => "LF",
                          :semicolon => "Semicolon", :other => "Other")

_quote(s::AbstractString) =
    "\"" * replace(String(s), "\\" => "\\\\", "\"" => "\\\"") * "\""
_quote(c::Char) = _quote(string(c))
_list(xs) = "{" * join((_quote(x) for x in xs), ", ") * "}"

"""
    import_settings_script(opts) -> String

`Import Settings( ... )` text for `opts`, using the dialog's keyword names.
`Footer Skip`, `Column Names` and `Missing Strings` are QingFeng additions and are
emitted only when set. `:auto` selections are omitted.
"""
function import_settings_script(o::TextImportOptions)
    parts = String[]
    if o.end_of_line !== :auto
        push!(parts, "End Of Line( $(_LINE_NAMES[o.end_of_line]) )")
        o.end_of_line === :other && push!(parts, "EOLOther( $(_quote(o.end_of_line_other)) )")
    end
    if o.end_of_field !== :auto
        push!(parts, "End Of Field( $(_FIELD_NAMES[o.end_of_field]) )")
        o.end_of_field === :other && push!(parts, "EOFOther( $(_quote(o.end_of_field_other)) )")
    end
    push!(parts, "Strip Quotes( $(Int(o.strip_quotes)) )")
    push!(parts, "Labels( $(Int(o.labels)) )")
    push!(parts, "Column Names Start( $(o.column_names_start) )")
    push!(parts, "Data Starts( $(resolved_data_starts(o)) )")
    push!(parts, o.lines_to_read > 0 ? "Lines To Read( $(o.lines_to_read) )" :
                                       "Lines To Read( \"All\" )")
    o.footer_skip > 0 && push!(parts, "Footer Skip( $(o.footer_skip) )")
    isempty(o.column_names) || push!(parts, "Column Names( $(_list(o.column_names)) )")
    isempty(o.missing_strings) || push!(parts, "Missing Strings( $(_list(o.missing_strings)) )")
    return "Import Settings( " * join(parts, ", ") * " )"
end
