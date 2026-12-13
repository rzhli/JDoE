"""
    JDoECore

Shared contracts for the JDoE workbench. Nothing in this package performs
statistics or knows about a GUI:

  * the report tree (`ReportNode` / `AnalysisReport`) that every platform
    returns,
  * text rendering of that tree (`render_text`),
  * the `Session` holder — the active table plus the recorded script log.

Dependency direction: `JDoECore` is a leaf; all other `JDoE*` packages depend
on it, never the other way round.
"""
module JDoECore

using Printf

include("report.jl")
include("render.jl")
include("session.jl")

export ReportNode, TitleNode, TextNode, TableNode, OutlineNode, PlotNode,
       PlotSpec, AnalysisReport,
       render_text, format_number, format_pvalue,
       Session, require_table, record!, script_log

end # module
