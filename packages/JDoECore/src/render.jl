# ---------------------------------------------------------------------------
# Rendering a report tree to text. Computing and rendering stay separate: the
# same tree can later be rendered to a desktop, HTML or a journal.
# ---------------------------------------------------------------------------

const INDENT = "  "

"""
    render_text(x) -> String

Plain-text rendering of an `AnalysisReport` or any result struct that defines
`show(io, ::MIME"text/plain", x)`.
"""
render_text(x) = sprint(show, MIME("text/plain"), x)

function Base.show(io::IO, ::MIME"text/plain", r::AnalysisReport)
    print(io, "Platform: ")
    println(io, r.platform)
    println(io)
    for (i, node) in enumerate(r.root.children)
        _render(io, node, 0)
    end
    return nothing
end

_render(io::IO, n::TitleNode, depth::Int) = println(io, INDENT^depth, n.text)

_render(io::IO, n::TextNode, depth::Int) = println(io, INDENT^depth, n.text)

function _render(io::IO, n::OutlineNode, depth::Int)
    println(io, INDENT^depth, n.text)
    for child in n.children
        _render(io, child, depth + 1)
    end
    return nothing
end

_render(io::IO, n::PlotNode, depth::Int) =
    println(io, INDENT^depth, "[plot: ", n.spec.kind, "]")

function _render(io::IO, n::TableNode, depth::Int)
    _print_table(io, n.columns,
                 [[_cell(x) for x in row] for row in n.rows],
                 INDENT^depth)
    # Wide tables still read correctly when empty.
    isempty(n.rows) && println(io, INDENT^depth, "(no rows)")
    return nothing
end

# ---------------------------------------------------------------------------
# Cell formatting
# ---------------------------------------------------------------------------

"""
    format_number(x) -> String

Compact numeric formatting used in tables: missing and non-finite values
render as a single `.`, integers without a decimal point, other reals with six
significant digits.
"""
format_number(x) = _cell(x)

_cell(::Missing) = "."
_cell(::Nothing) = "."
_cell(x::Bool) = x ? "1" : "0"
_cell(x::Integer) = string(x)
function _cell(x::Real)
    xf = Float64(x)
    isfinite(xf) || return "."
    if isinteger(xf) && abs(xf) < 1e15
        return string(Int(xf))
    end
    return @sprintf("%.6g", xf)
end
_cell(x::AbstractString) = String(x)
_cell(x::Symbol) = String(x)
_cell(x) = string(x)

"""
    format_pvalue(p) -> String

Formatting used for p-values: `<0.0001`, four decimals otherwise, `.` for a
non-finite value.
"""
function format_pvalue(p::Real)
    isfinite(p) || return "."
    p < 1e-4 && return "<0.0001"
    return @sprintf("%.4f", p)
end
format_pvalue(::Missing) = "."

# ---------------------------------------------------------------------------
# Plain table renderer shared by all nodes
# ---------------------------------------------------------------------------

function _print_table(io::IO, header::Vector{String},
                      rows::Vector{Vector{String}}, indent::AbstractString = "")
    isempty(header) && return nothing
    widths = [maximum(textwidth, vcat(header[j], [r[j] for r in rows]))
              for j in eachindex(header)]
    cell(s, j) = j == 1 ? rpad(s, widths[j]) : lpad(s, widths[j])
    println(io, indent,
            join((cell(header[j], j) for j in eachindex(header)), "  "))
    println(io, indent,
            join((repeat("─", widths[j]) for j in eachindex(header)), "  "))
    for r in rows
        println(io, indent,
                join((cell(r[j], j) for j in eachindex(r)), "  "))
    end
    return nothing
end
