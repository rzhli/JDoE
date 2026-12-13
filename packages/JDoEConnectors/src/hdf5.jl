# ---------------------------------------------------------------------------
# HDF5 import — `HDF5.jl` underneath. Observed vocabulary: "Import HDF5
# Tables", "Select from these compatible data sets", "HDF5 Data File". No
# HDF5 samples exist in the vault, so tests build their own files.
# ---------------------------------------------------------------------------

"""
    hdf5_datasets(path) -> Vector{String}

Array-valued entry names in an HDF5 file (the reference's "Select from
these compatible data sets" picker).
"""
function hdf5_datasets(path::AbstractString)
    out = String[]
    HDF5.h5open(String(path), "r") do f
        for k in keys(f)
            r = try
                read(f[k])
            catch
                nothing
            end
            r isa AbstractArray && push!(out, String(k))
        end
    end
    return out
end

"""
    read_hdf5(path; dataset = nothing, column_names = nothing) -> DataTable

Import one HDF5 dataset: a 1-D dataset becomes one column, a 2-D dataset
(rows x columns) becomes a table. Column names default to `"Column 1"`...
(the reference shows a dataset picker but the vault has no HDF5 sample to
pin attribute-based names — *Inferred*).
"""
function read_hdf5(path::AbstractString; dataset = nothing, column_names = nothing)
    ds = ""
    arr = nothing
    HDF5.h5open(String(path), "r") do f
        names_ = [String(k) for k in keys(f)]
        ds = dataset === nothing ?
             (isempty(names_) ? throw(ArgumentError("HDF5 file has no datasets.")) :
              names_[1]) : String(dataset)
        arr = read(f[ds])
    end
    arr isa AbstractArray ||
        throw(ArgumentError("HDF5 entry $(ds) is not an array."))
    if ndims(arr) == 1
        nm = column_names === nothing ? "Column 1" : String(column_names[1])
        return DataTable(ds; columns = Column[Column(nm, [arr[i] for i in eachindex(arr)])])
    elseif ndims(arr) == 2
        cols = Column[]
        for j in 1:size(arr, 2)
            nm = column_names === nothing ? "Column " * string(j) : String(column_names[j])
            push!(cols, Column(nm, [arr[i, j] for i in 1:size(arr, 1)]))
        end
        return DataTable(ds; columns = cols)
    end
    throw(ArgumentError("HDF5 dataset $(ds) has $(ndims(arr)) dimensions; only 1- and 2-D import."))
end
