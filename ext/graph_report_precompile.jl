# The first report of a platform otherwise compiles its analysis and the plot
# rendering in the user's session: 24 s for Distribution, 13 s for Fit Model,
# 9 s for a bivariate fit (measured 2026-11-17). Launch the platforms once
# while this extension's cache is built so that work is stored with it.
function _report_cache_table()
    n = 24
    return DataTable("Report cache"; columns = [
        Column("Response", Union{Missing,Float64}[10 + 0.8i + 3sin(i) for i in 1:n]),
        Column("Second", Union{Missing,Float64}[5 + 0.3i + 2cos(1.7i) for i in 1:n]),
        Column("Factor", Union{Missing,Float64}[Float64(i) for i in 1:n]),
        Column("Group", Union{Missing,String}[("A", "B", "C")[mod1(i, 3)] for i in 1:n]),
        Column("Block", Union{Missing,String}[("P", "Q")[mod1(i + (i > 12), 2)] for i in 1:n]),
    ])
end

# Role lists are boxed arrays, as the native bridge delivers them.
const _REPORT_CACHE_LAUNCHES = (
    ("Distribution", ("y" => Any["Response", "Group"],)),
    ("FitYbyX", ("y" => Any["Response"], "x" => Any["Factor"])),
    ("FitYbyX", ("y" => Any["Response"], "x" => Any["Group"])),
    ("FitYbyX", ("y" => Any["Block"], "x" => Any["Factor"])),
    ("FitModel", ("y" => Any["Response"], "x" => Any["Factor", "Group"])),
    ("PrincipalComponents", ("y" => Any["Response", "Second", "Factor"],)),
    ("FactorAnalysis", ("y" => Any["Response", "Second", "Factor"],)),
    ("PartialLeastSquares", ("y" => Any["Response"], "x" => Any["Second", "Factor"])),
    ("ControlChart", ("y" => Any["Response"],)),
    ("Pareto", ("y" => Any["Group"],)),
    ("Partition", ("y" => Any["Response"], "x" => Any["Factor", "Group"])),
    ("Profiler", ("y" => Any["Response"], "x" => Any["Factor", "Second"])),
    ("ContourProfiler", ("y" => Any["Response"], "x" => Any["Factor", "Second"])),
    ("Survival", ("y" => Any["Factor"], "x" => Any["Group"])),
)

# A platform that fails here only loses its cached code; it must not stop the
# graphics extension from loading.
function _report_cache_launches()
    QingFeng.SESSION[] = Session(_report_cache_table(), "", String[])
    for (platform, roles) in _REPORT_CACHE_LAUNCHES
        try
            QingFeng.desktop_dispatch(QingFeng._desktop_native(Dict{String,Any}(
                "op" => "launch", "platform" => platform, "roles" => Dict{String,Any}(roles))))
        catch
        end
    end
    return nothing
end
