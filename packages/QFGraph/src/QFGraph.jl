"""
    QFGraph

Graphics layer (P4): turns the `PlotSpec` placeholders that every platform
report carries into Makie figures, rendered by CairoMakie (PNG / SVG / PDF).
The report tree stays data-only; this package is the only place that knows
Makie.

API: `figure(spec; data, size, title)`, `figures(report; data)`,
`plot_specs(report)`, `render_report(report, dir; format, data)`,
`save_figure(path, fig)`, `plot_kinds()`.
"""
module QFGraph

using CairoMakie
using LinearAlgebra
using Statistics
# Makie exports its own `PlotSpec`; take the report types from QFCore explicitly.
using QFCore: PlotSpec, PlotNode, OutlineNode, TableNode, TextNode, TitleNode, ReportNode, AnalysisReport
using QFData
using QFData: DataTable, column

export figure, figures, plot_specs, render_report, render_plot, save_figure, plot_kinds

const _PALETTE = CairoMakie.Makie.wong_colors()
_color(i::Integer) = _PALETTE[mod1(i, length(_PALETTE))]

_floats(v) = Float64[Float64(x) for x in v if x isa Real && isfinite(x)]
_nanfloats(v) = Float64[(x isa Real && isfinite(x)) ? Float64(x) : NaN for x in v]
_opt(spec::PlotSpec, key::String, default) = get(spec.options, key, default)
_dat(spec::PlotSpec, key::String) =
    haskey(spec.data, key) ? spec.data[key] : throw(ArgumentError("PlotSpec :$(spec.kind) lacks data[\"$key\"]."))
_bins(n::Integer) = clamp(round(Int, sqrt(max(n, 1))), 5, 50)

"A renderer needs the data table (column references only in the spec)."
struct NeedsData <: Exception
    msg::String
end

function _column(data, name)
    data === nothing && throw(NeedsData("needs the data table for column $(name)"))
    QFData.has_column(data, Symbol(name)) || throw(NeedsData("the data table has no column $(name)"))
    return column(data, Symbol(name)).data
end

function _placeholder!(fig, msg::AbstractString)
    ax = Axis(fig[1, 1])
    hidedecorations!(ax)
    hidespines!(ax)
    xlims!(ax, 0, 1)
    ylims!(ax, 0, 1)
    text!(ax, 0.5, 0.5; text = string(msg), align = (:center, :center), fontsize = 13)
    return fig
end

include("kinds.jl")

"""
    plot_kinds() -> Vector{Symbol}

The plot kinds this backend renders.
"""
plot_kinds() = copy(_KINDS)

_implemented(kind::Symbol) = kind in _KINDS

"""
    figure(spec::PlotSpec; data = nothing, size = (640, 420), title = nothing) -> Figure

Render one plot spec. Specs that only reference columns (scatterplot matrix,
actual by predicted, degradation, Fit Life by X scatter) take the `DataTable`
in `data`; without it, or for an unknown kind, the figure carries a text
placeholder instead of throwing.
"""
const _CJK_FONT_CACHE = Ref{Union{Nothing,String,Missing}}(missing)

function _cjk_font()
    cached = _CJK_FONT_CACHE[]
    cached !== missing && return cached
    candidates = (
        "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
        joinpath(get(ENV, "WINDIR", "C:/Windows"), "Fonts", "msyh.ttc"),
        "/System/Library/Fonts/PingFang.ttc",
    )
    found = nothing
    for c in candidates
        if isfile(c)
            found = c
            break
        end
    end
    _CJK_FONT_CACHE[] = found
    return found
end

function figure(spec::PlotSpec; data = nothing, size = (640, 420), title = nothing)
    if spec.kind == :color_map_correlations
        side = 16length(_dat(spec, "names")) + 180
        size = (max(size[1], side), max(size[2], side))
    end
    # Makie's bundled fonts do not cover CJK. Use the same system font family
    # as the desktop where available, including axis labels and bold titles.
    font = _cjk_font()
    fig = if font === nothing
        Figure(size = size)
    else
        Figure(size = size, fonts = (; regular=font, bold=font, italic=font, bold_italic=font))
    end
    if _implemented(spec.kind)
        try
            _draw!(fig, Val(spec.kind), spec, data)
        catch err
            err isa NeedsData || rethrow()
            _placeholder!(fig, ":$(spec.kind) " * err.msg)
        end
    else
        _placeholder!(fig, "No renderer for plot kind :$(spec.kind)")
    end
    title === nothing || Label(fig[0, :], string(title); fontsize = 14, font = :bold, tellwidth = false)
    return fig
end

figure(node::PlotNode; kw...) = figure(node.spec; kw...)

"""
    plot_specs(report::AnalysisReport) -> Vector{(path, spec)}

Every plot spec of a report with its outline path ("Distributions > y").
"""
function plot_specs(report::AnalysisReport)
    out = NamedTuple{(:path, :spec),Tuple{String,PlotSpec}}[]
    _walk!(out, report.root, String[report.root.text])
    return out
end

function _walk!(out, node::ReportNode, path::Vector{String})
    if node isa PlotNode
        push!(out, (path = join(path, " > "), spec = node.spec))
    elseif node isa OutlineNode
        for c in node.children
            _walk!(out, c, c isa OutlineNode ? vcat(path, c.text) : path)
        end
    end
    return out
end

"""
    figures(report::AnalysisReport; data = nothing, size = (640, 420)) -> Vector{(path, kind, figure)}

Render every plot of a report, titled by its outline path.
"""
function _compact_size(kind::Symbol)
    if kind in (:residual_by_predicted, :residual_by_row, :studentized_residuals)
        return (400, 185)
    end
    return (360, 290)
end

function figures(report::AnalysisReport; data = nothing, size = (640, 420))
    return [(path = p.path, kind = p.spec.kind, figure = figure(p.spec; data = data,
                size = _opt(p.spec, "compact_report", false) ? _compact_size(p.spec.kind) : size,
                title = _opt(p.spec, "compact_report", false) ? nothing : p.path))
            for p in plot_specs(report)]
end

"""
    save_figure(path, fig; px_per_unit = 2) -> path

Write a figure as PNG (raster, `px_per_unit`), SVG or PDF by the extension.
"""
function save_figure(path::AbstractString, fig::Figure; px_per_unit::Real = 2)
    if endswith(lowercase(path), ".png")
        save(path, fig; px_per_unit = px_per_unit)
    else
        save(path, fig)
    end
    return String(path)
end

function render_plot(spec::PlotSpec, path::AbstractString; data = nothing, size = (640, 420))
    compact = _opt(spec, "compact_report", false)
    fig = figure(spec; data = data,
                 size = compact ? _compact_size(spec.kind) : size,
                 title = nothing)
    mkpath(dirname(path))
    return save_figure(path, fig; px_per_unit = compact ? 1.25 : 2)
end

"""
    render_report(report, dir; format = :png, data = nothing, size = (640, 420)) -> Vector{String}

Render every plot of a report into `dir` as `plot_01_<kind>.<format>` … and
return the paths. Streams one figure at a time to reduce peak memory and GC pause.
"""
function render_report(report::AnalysisReport, dir::AbstractString; format::Symbol = :png, data = nothing,
                       size = (640, 420))
    format in (:png, :svg, :pdf) || throw(ArgumentError("format must be :png, :svg or :pdf."))
    mkpath(dir)
    paths = String[]
    for (i, p) in enumerate(plot_specs(report))
        compact = _opt(p.spec, "compact_report", false)
        fig = figure(p.spec; data = data,
                     size = compact ? _compact_size(p.spec.kind) : size,
                     title = compact ? nothing : p.path)
        path = joinpath(dir, "plot_" * lpad(i, 2, '0') * "_" * String(p.spec.kind) * "." * String(format))
        push!(paths, save_figure(path, fig; px_per_unit = compact ? 1.25 : 2))
    end
    return paths
end

end # module
