# Compile the Excel wizard's read/apply paths when installing/updating the
# package cache. No user workbook, UI state, or database connection is touched.
@setup_workload begin
    directory = mktempdir()
    try
        path = joinpath(directory, "preview.xlsx")
        XLSX.openxlsx(path; mode="w") do workbook
            sheet = workbook[1]
            sheet["A1"] = "Group"
            sheet["B1"] = "Response"
            sheet["A2"] = "Batch A"
            sheet["B2"] = 1.25
            sheet["A3"] = "Validation"
            sheet["B3"] = 2.5
        end
        @compile_workload begin
            excel_sheet_names(path)
            source = prepare_excel_import(path)
            for suppress in (true, false)
                read_excel_import(source, Dict{String,Any}("suppress_empty_columns"=>suppress))
            end
        end
    finally
        rm(directory; recursive=true, force=true)
    end
end
