module JDoEGraphConnectorsExt

using JDoE, JDoEGraph, JDoEConnectors, JDoECore, JDoEData
using PrecompileTools: @setup_workload, @compile_workload

# Connector methods add another invalidation world. This companion is loaded
# only when both optional packages are already in use; it loads neither early.
include("graph_report_precompile.jl")
include("graph_data_filter_precompile.jl")

end
