# ---------------------------------------------------------------------------
# The report contract
#
# Every analysis returns an `AnalysisReport`. The report is a tree of nodes
# that a front end, a text renderer or a journal can walk. Analysis code never
# returns preformatted strings.
# ---------------------------------------------------------------------------

"""
    ReportNode

Abstract supertype of every node in a report tree.
"""
abstract type ReportNode end

"""
    TitleNode(text)

Standalone heading, usually the first child of a platform report.
"""
struct TitleNode <: ReportNode
    text::String
end
TitleNode(text::AbstractString) = TitleNode(String(text))

"""
    TextNode(text)

A paragraph of plain text (a note, a warning, an interpretation).
"""
struct TextNode <: ReportNode
    text::String
end
TextNode(text::AbstractString) = TextNode(String(text))

"""
    OutlineNode(text, children)

An outlined section: a heading plus child nodes.
"""
struct OutlineNode <: ReportNode
    text::String
    children::Vector{ReportNode}
    meta::Dict{String,Any}
end
OutlineNode(text::AbstractString, children::AbstractVector; meta::AbstractDict = Dict{String,Any}()) =
    OutlineNode(String(text), ReportNode[children...], Dict{String,Any}(meta))
OutlineNode(text::AbstractString, child::ReportNode; meta::AbstractDict = Dict{String,Any}()) =
    OutlineNode(String(text), ReportNode[child], Dict{String,Any}(meta))

# A table row holds arbitrary cells; formatting happens in the renderer.
"""
    TableNode(columns, rows; meta = Dict())

A rectangular table. `meta` carries non-rendered facts about the table (raw
values, footnotes, significance flags) so a front end can style or export it
without re-parsing strings.
"""
struct TableNode <: ReportNode
    columns::Vector{String}
    rows::Vector{Vector{Any}}
    meta::Dict{String,Any}
end
TableNode(columns::AbstractVector, rows::AbstractVector;
          meta::AbstractDict = Dict{String,Any}()) =
    TableNode(String.(columns), Vector{Any}[Any[r...] for r in rows],
              Dict{String,Any}(meta))

"""
    PlotSpec(kind; data = Dict(), options = Dict())

Backend-independent description of a plot. The graphics package turns one of
these into a figure; at the report level it is only data.
"""
struct PlotSpec
    kind::Symbol
    data::Dict{String,Any}
    options::Dict{String,Any}
end
PlotSpec(kind::Symbol; data::AbstractDict = Dict{String,Any}(),
         options::AbstractDict = Dict{String,Any}()) =
    PlotSpec(kind, Dict{String,Any}(data), Dict{String,Any}(options))

"""
    PlotNode(spec)

A placeholder node for a plot, rendered as `[plot: <kind>]` in text.
"""
struct PlotNode <: ReportNode
    spec::PlotSpec
end

"""
    AnalysisReport(platform, input, root, script)

The single result type of every platform.

Fields:
  * `platform` — `:Distribution`, `:FitYbyX`, `:FitModel`, ….
  * `input` — the role mapping used, e.g. `Dict(:Y => ["Yield"])`. Kept so an
    analysis can be re-run and scripted later.
  * `root` — an `OutlineNode` holding the rendered report tree.
  * `script` — the statement(s) that reproduce this analysis.
"""
struct AnalysisReport
    platform::Symbol
    input::Dict{Symbol,Any}
    root::OutlineNode
    script::Vector{String}
end

AnalysisReport(platform::Symbol, input::AbstractDict, root::OutlineNode;
               script::AbstractVector{<:AbstractString} = String[]) =
    AnalysisReport(platform, Dict{Symbol,Any}(input), root, String.(script))

Base.show(io::IO, r::AnalysisReport) =
    print(io, "AnalysisReport(", r.platform, ", ", length(r.root.children),
          " nodes, ", length(r.script), " script statements)")
