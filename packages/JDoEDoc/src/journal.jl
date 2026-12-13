# ---------------------------------------------------------------------------
# Journal (.jdoejrn) — an appendable report / text sequence.
#
# The reference journal (`Samples/STIPS/White_Polymer.jrn`) is a text display
# tree separated by U+2028: `ListBox(vertical,near,sub( OutlineBox( open(0),
# title("..."), sub( ... ) ), TextEditBox("...",wrapWidth(17)), tFrameBox(
# ... ), PictureBox( sub( PictBox( picture( size(w,h), png(n,"base64") ) ) )
# ) ... ))`. This reader models outlines, text, tables (a JDoE form
# `TableBox( cols(...), rows(...) )`), and pictures; every other box is
# preserved as an `OpaqueNode` carrying its re-parseable source text.
# ---------------------------------------------------------------------------

"An embedded picture (PNG bytes), as journals carry them."
struct PictureNode <: ReportNode
    png::Vector{UInt8}
end

"A display box outside the modeled subset, kept as re-parseable text."
struct OpaqueNode <: ReportNode
    text::String
end

# The reference stores a picture as a zlib stream of the PNG (`png( nbytes,
# ... )` carries the decompressed size and the base64 is cut into ~250-char
# string chunks).
function _png_payload(bytes::Vector{UInt8}, n::Int)
    length(bytes) >= 2 && bytes[1] == 0x78 || return bytes
    return transcode(CodecZlib.ZlibDecompressor, bytes)
end

_png_compress(png::Vector{UInt8}) = transcode(CodecZlib.ZlibCompressor, png)

# keep test/diagnostic output short: these nodes can carry 64KB of base64
Base.show(io::IO, o::OpaqueNode) =
    print(io, "OpaqueNode(\"", first(o.text, min(length(o.text), 48)), "\"…, ", length(o.text), " chars)")
Base.show(io::IO, p::PictureNode) = print(io, "PictureNode(", length(p.png), " bytes)")

mutable struct Journal
    title::String
    items::Vector{ReportNode}
end

Journal(; title::AbstractString = "Journal") = Journal(String(title), ReportNode[])

"""
    append!(journal, item) -> journal

Append a platform report, a report node, a message string (as a text item)
or a `PictureNode`.
"""
Base.append!(j::Journal, r::AnalysisReport) = (push!(j.items, r.root); j)
Base.append!(j::Journal, n::ReportNode) = (push!(j.items, n); j)
Base.append!(j::Journal, s::AbstractString) = (push!(j.items, TextNode(String(s))); j)

# Writer ----------------------------------------------------------------------

function _journal_cell(v)
    v === missing && return "."
    v isa AbstractString && return JDoEScript.script_string(v)
    v isa Bool && return v ? "1" : "0"
    v isa Real && return string(v)
    return JDoEScript.script_string(string(v))
end

_journal_item(n::OutlineNode) =
    "OutlineBox( open( 1 ), title( $(JDoEScript.script_string(n.text)) ), sub( " *
    join((_journal_item(c) for c in n.children), ", ") * " ) )"
_journal_item(t::TitleNode) =
    "OutlineBox( open( 1 ), title( $(JDoEScript.script_string(t.text)) ), sub( ) )"
_journal_item(t::TextNode) = "TextEditBox( $(JDoEScript.script_string(t.text)) )"
_journal_item(t::TableNode) =
    "TableBox( cols( " * join((JDoEScript.script_string(c) for c in t.columns), ", ") * " ), rows( " *
    join(("{" * join((_journal_cell(c) for c in row), ", ") * "}" for row in t.rows), ", ") * " ) )"
function _journal_item(p::PictureNode)
    comp = _png_compress(p.png)
    return "PictureBox( sub( PictBox( picture( png( $(length(p.png)), " *
           JDoEScript.script_string(base64encode(comp)) * " ) ) ) ) )"
end
_journal_item(p::PlotNode) =
    "PlotBox( $(JDoEScript.script_string(string(p.spec.kind))) )"
_journal_item(o::OpaqueNode) = o.text
_journal_item(n) = throw(ArgumentError("Journal cannot serialize a $(typeof(n))."))

"""
    journal_text(journal) -> String

The journal as document text (header line + one `ListBox( vertical, near,
sub( ... ) )` display tree).
"""
function journal_text(j::Journal)
    body = "ListBox( vertical, near, sub( " *
           join((_journal_item(it) for it in j.items), ", ") * " ) )"
    return _doc_header("journal") * "\n" * body * "\n"
end

"""
    save_journal(journal, path) -> path

Write the journal as `.jdoejrn` text.
"""
function save_journal(j::Journal, path::AbstractString)
    open(path, "w") do io
        print(io, journal_text(j))
    end
    return String(path)
end

# Reader ----------------------------------------------------------------------

function _journal_subs(call)
    sub = _first_call(_cargs(call), :sub)
    return sub === nothing ? Any[] : _cargs(sub)
end

function _journal_title(call)
    t = _first_call(_cargs(call), :title)
    t === nothing && return ""
    a = _arg_at(t, 1)
    return a isa AbstractString ? String(a) : ""
end

function _find_png(call)
    _chead(call) === :png && return call
    for a in _cargs(call)
        a isa Expr && (r = _find_png(a); r === nothing || return r)
    end
    return nothing
end

function _journal_table(call)
    cols = _first_call(_cargs(call), :cols)
    rows = _first_call(_cargs(call), :rows)
    (cols === nothing || rows === nothing) &&
        throw(ArgumentError("TableBox expects cols( ... ) and rows( ... )."))
    columns = String[]
    for c in _cargs(cols)
        c isa AbstractString || throw(ArgumentError("TableBox columns must be strings."))
        push!(columns, String(c))
    end
    body = Vector{Any}[]
    for r in _cargs(rows)
        (r isa Expr && r.head === :list) || throw(ArgumentError("TableBox rows must be { ... } lists."))
        push!(body, Any[_journal_cell_value(c) for c in r.args])
    end
    return TableNode(columns, body)
end

_journal_cell_value(c) = c === :missing || c isa Expr ? missing : c
_journal_cell_value(::Missing) = missing

function _journal_child(call, src::String, spans)::Vector{ReportNode}
    h = _chead(call)
    if h === :listbox || h === :borderbox || h === :lineupbox || h === :sub
        out = ReportNode[]
        subs = _journal_subs(call)
        if isempty(subs) && h === :listbox
            subs = Any[a for a in _cargs(call) if !(a isa Symbol)]
        end
        for sub in subs
            append!(out, _journal_child(sub, src, spans))
        end
        return out
    elseif h === :outlinebox
        kids = ReportNode[]
        for sub in _journal_subs(call)
            append!(kids, _journal_child(sub, src, spans))
        end
        return ReportNode[OutlineNode(_journal_title(call), kids)]
    elseif h === :texteditbox || h === :stringeditbox
        a = _arg_at(call, 1)
        a isa AbstractString && return ReportNode[TextNode(String(a))]
    elseif h === :tablebox
        return ReportNode[_journal_table(call)]
    elseif h === :picturebox || h === :pictbox
        p = _find_png(call)
        if p !== nothing
            a = _cargs(p)
            # the reference wraps the base64 into many short string chunks:
            # png( nbytes, "chunk", "chunk", ... )
            chunks = String[String(x) for x in a[2:end] if x isa AbstractString]
            if !isempty(a) && length(chunks) == length(a) - 1 && !isempty(chunks)
                bytes = base64decode(join(chunks))
                n = a[1] isa Real ? Int(a[1]) : length(bytes)
                return ReportNode[PictureNode(_png_payload(bytes, n))]
            end
        end
    end
    return ReportNode[OpaqueNode(_node_text(call, src, spans))]
end

"""
    journal_from_text(text) -> Journal

Parse journal document text (the reference `.jrn` shape or a file written by
`save_journal`).
"""
function journal_from_text(text::AbstractString; title::AbstractString = "Journal")
    e, src, spans = _parse_doc(text)
    stmts = e isa Expr && e.head === :block ? e.args : Any[e]
    items = ReportNode[]
    for root in stmts
        if _chead(root) === :listbox
            for sub in _journal_subs(root)
                append!(items, _journal_child(sub, src, spans))
            end
        else
            append!(items, _journal_child(root, src, spans))
        end
    end
    isempty(items) && throw(ArgumentError("Not a journal document (no display boxes found)."))
    return Journal(String(title), items)
end

"""
    load_journal(path) -> Journal

Read a `.jdoejrn` file (or a reference `.jrn` display-tree text).
"""
load_journal(path::AbstractString; kwargs...) =
    journal_from_text(_read_doc_text(path); kwargs...)
