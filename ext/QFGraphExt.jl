module QFGraphExt

using QingFeng, QFGraph, QFCore, QFData
using PrecompileTools: @setup_workload, @compile_workload

include("graph_report_precompile.jl")
include("graph_data_filter_precompile.jl")

end
