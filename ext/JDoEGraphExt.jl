module JDoEGraphExt

using JDoE, JDoEGraph, JDoECore, JDoEData
using PrecompileTools: @setup_workload, @compile_workload

include("graph_report_precompile.jl")
include("graph_data_filter_precompile.jl")

end
