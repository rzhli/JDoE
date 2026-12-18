# Formula Editor services. Source and preview are read-only; apply stages the
# complete dependency graph before publishing any column or recording a script.

function _desktop_formula_catalog()
    entries = Dict{String,Any}[]
    function add(group, name, template, help="")
        name in list_formula_functions() || error("Catalog function '$name' is not implemented.")
        push!(entries, Dict("group"=>group, "name"=>name, "template"=>template,
            "help"=>isempty(help) ? template : help))
    end
    for (name, op) in [("Add","+"),("Subtract","-"),("Multiply","*"),("Divide","/"),("Power","^")]
        add("Arithmetic",name,"(«x» $op 1)")
    end
    add("Arithmetic","Minus","(-«x»)")
    for name in ["Log","Log10","Exp","Sqrt","Abs","Floor","Ceiling","Sin","Cos","Tan",
        "SinH","CosH","TanH","ArcSin","ArcCos","ArcTan","ArcSinH"]
        add("Mathematical", name, "$name(«x»)")
    end
    add("Mathematical","Round","Round(«x», 2)","Round(value, decimal places)")
    add("Mathematical","Modulo","Modulo(«x», 2)")
    add("Mathematical","Pi","Pi()")
    for (name, op) in [("Equal","=="),("Not Equal","!="),("Less","<"),("Less Or Equal","<="),
        ("Greater",">"),("Greater Or Equal",">=")]
        add("Conditional",name,"(«x» $op 0)")
    end
    add("Conditional","Not","!(«x»)")
    add("Conditional","If","If(«x» > 0, 1, 0)","If(condition, true result, false result); missing condition returns missing.")
    add("Conditional","IfMZ","IfMZ(«x» > 0, 1, 0)","IfMZ treats a missing condition as false.")
    add("Conditional","Match","Match(«x», 1, \"One\", \"Other\")")
    add("Conditional","MatchMZ","MatchMZ(«x», 0, \"Zero\", \"Other\")")
    for name in ["Maximum","Minimum","Max","Min","Mean","Sum"]
        add("Statistics",name,"$name(«x», 1)","$name(value, ...); missing values propagate.")
    end
    for name in ["Row Mean","Row Sum","Row Minimum","Row Maximum","Row Median","Row Std Dev","Row N","Row N Missing"]
        add("Statistics",name,"$name(1, «x», 1)","$name(skip missing: 1 or 0, value, ...)")
    end
    for name in ["Col Mean","Col Std Dev","Col Min","Col Max","Col Sum","Col N","Col N Missing","Col Standardize"]
        add("Column",name,"$name(«x»)","$name(column); uses all source rows, including excluded and hidden rows.")
    end
    add("Column","Col Quantile","Col Quantile(«x», 0.5)","Col Quantile(column, probability from 0 to 1)")
    add("Column","Lag","Lag(«x», 1)","Lag(expression, row offset); outside the table returns missing.")
    for name in ["Row","N Row","N Rows"]
        add("Row",name,"$name()")
    end
    add("Missing", "Is Missing", "Is Missing(«x»)")
    add("Missing", "Empty", "Empty()")
    add("Character","Concat","(«x» || \" text\")")
    add("Character","Char","Char(«x»)","Convert a value to text; missing becomes a dot.")
    add("Character","Num","Num(«x»)","Convert text to a number; nonnumeric text returns missing.")
    add("Character","Word","Word(1, «x»)","Word(index, text, optional delimiters)")
    add("Character","Format","Format(«x», \"Fixed Dec\", 2)","Format(value, \"Best\") or Format(value, \"Fixed Dec\", decimals)")
    add("Random","Random Uniform","Random Uniform(0, 1)","Random Uniform(lower, upper)")
    add("Random","Random Normal","Random Normal(0, 1)","Random Normal(mean, standard deviation)")
    add("Random","Random Weibull","Random Weibull(2, 1)","Random Weibull(shape, scale); both must be positive.")
    for name in ["Weibull Density","Weibull Distribution"]
        add("Probability",name,"$name(«x», 2, 1)","$name(value, shape, scale); shape and scale must be positive.")
    end
    add("Probability","Weibull Quantile","Weibull Quantile(0.5, 2, 1)","Weibull Quantile(probability, shape, scale)")
    add("Probability","SHASHTrans","SHASHTrans(«x», 0, 1, 0, 1)",
        "SHASHTrans(x, gamma, delta, theta, sigma) = sinh(delta * asinh((x - theta)/sigma) - gamma)")
    add("Iteration","Summation","Summation(i = 1, 3, i * «x»)")
    add("Iteration","Product","Product(i = 1, 3, i * «x»)")
    add("Iteration","Local","Local({a = «x»}, a * 2)")
    entries
end

function _desktop_imported_formula_map(table::DataTable)
    out = Dict{String,String}()
    cached = get(table.metadata, "cached_formulas", nothing)
    if cached isa AbstractDict
        for (k, v) in cached
            s = strip(string(v))
            isempty(s) || (out[string(k)] = s)
        end
    end
    raw = get(table.metadata, "jmp", nothing)
    raw isa AbstractDict || return out
    cols = get(raw, "columns", nothing)
    cols isa AbstractVector || return out
    for c in cols
        c isa AbstractDict || continue
        cname = string(get(c, "name", ""))
        (isempty(cname) || haskey(out, cname)) && continue
        props = get(c, "properties", nothing)
        props isa AbstractVector || continue
        for p in props
            s = string(p)
            if startswith(s, "Formula(") && endswith(s, ")")
                out[cname] = s[9:prevind(s, lastindex(s))]
                break
            end
        end
    end
    return out
end

function _desktop_imported_formula_text(table::DataTable, colname::AbstractString)
    return get(_desktop_imported_formula_map(table), String(colname), nothing)
end

function _desktop_formula_source(request)
    table = _desktop_current_table(request)
    original = _desktop_string(request, "column"; default="", empty=true)
    current = isempty(original) ? nothing : column(table, original)
    name = original
    if current === nothing
        name = "Formula"
        suffix = 2
        while has_column(table, name)
            name = "Formula $suffix"
            suffix += 1
        end
    end
    imported_map = _desktop_imported_formula_map(table)
    property = current === nothing ? nothing : get_property(current, Formula)
    imported_expr = (current !== nothing && property === nothing) ? get(imported_map, original, nothing) : nothing
    formula_text = property !== nothing ? string(property.expr) : (imported_expr === nothing ? "" : imported_expr)
    attrs = get(table.metadata, "desktop_columns", Dict())
    group_order = String[string(g) for g in get(table.metadata, "desktop_column_group_order", String[])]
    Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "column"=>original,
        "name"=>name, "formula"=>formula_text,
        "imported_formula"=>imported_expr !== nothing,
        "data_type"=>current === nothing ? "Numeric" : string(current.data_type),
        "modeling_type"=>current === nothing ? "Continuous" : string(current.modeling_type),
        "rows"=>n_rows(table), "suppressed"=>get(table.metadata,"suppress_formulas",false) === true,
        "group_order"=>group_order,
        "columns"=>[Dict("name"=>c.name,"reference"=>QFData._colref(c.name),
            "type"=>string(c.data_type),"modeling_type"=>string(c.modeling_type),
            "group"=>string(get(get(attrs, c.name, Dict()), "group", "")),
            "formula"=>has_property(c,Formula) || haskey(imported_map, c.name)) for c in table.columns],
        "catalog"=>_desktop_formula_catalog())
end

function _desktop_formula(request, apply::Bool)
    table = _desktop_current_table(request)
    original = _desktop_string(request, "column"; default="", empty=true)
    name = strip(_desktop_string(request, "name"))
    text = _desktop_string(request, "formula")
    length(text) <= 100_000 || throw(ArgumentError("Formula is too long."))
    kind = Symbol(_desktop_string(request,"data_type";default="Numeric"))
    kind in (:Numeric,:Character) || throw(ArgumentError("Choose Numeric or Character results."))
    modeling = Symbol(_desktop_string(request,"modeling_type";default=kind === :Numeric ? "Continuous" : "Nominal"))
    modeling in QFData.MODELING_TYPES || throw(ArgumentError("Invalid formula modeling type."))
    kind === :Character && modeling === :Continuous && throw(ArgumentError("Character results cannot use continuous modeling."))
    seed = _desktop_integer(request,"seed";default=1,min=0)
    if isempty(original)
        has_column(table,name) && throw(ArgumentError("Column '$name' already exists. Choose another name."))
    else
        has_column(table,original) || throw(ArgumentError("Column '$original' no longer exists."))
        name == original || throw(ArgumentError("Rename the column separately before editing its formula."))
    end
    staged = deepcopy(table)
    staged.metadata["suppress_formulas"] = false
    previous = isempty(original) ? nothing : column(table,original)
    data = kind === :Numeric ? Union{Missing,Float64}[missing for _ in 1:n_rows(table)] :
        Union{Missing,String}[missing for _ in 1:n_rows(table)]
    properties = previous === nothing ? QFData.ColumnProperty[] :
        QFData.ColumnProperty[p for p in previous.properties if !(p isa Formula)]
    push!(properties, Formula(text))
    proposed = Column(name,data;data_type=kind,modeling_type=modeling,properties)
    if previous === nothing
        add_column!(staged,proposed)
    else
        staged.columns[findfirst(c -> c.name == original,staged.columns)] = proposed
    end
    refresh_formulas!(staged; rng=QFData.Random.MersenneTwister(seed))
    values = column(staged,name).data
    suppressed = get(table.metadata,"suppress_formulas",false) === true
    if apply
        if suppressed
            # An explicit preview may calculate while the table is suppressed;
            # installing the formula preserves existing cells until a rerun.
            kept = previous === nothing ? data : QFData._formula_storage(previous.data,kind,name)
            staged_column = Column(name,kept;data_type=kind,modeling_type=modeling,properties)
            if previous === nothing
                add_column!(table,staged_column)
            else
                table.columns[findfirst(c -> c.name == original,table.columns)] = staged_column
            end
        else
            table.columns = staged.columns
        end
        statement = previous === nothing ?
            "Data Table( " * script_string(table.name) * " ) << New Column( " * script_string(name) * ", Formula( " * text * " ) );" :
            QFData._colref(name) * " << Set Formula( " * text * " );"
        record!(SESSION[], statement)
        _desktop_clear_report!()
    end
    Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[],"column"=>original,"name"=>name,"formula"=>text,
        "data_type"=>string(kind),"modeling_type"=>string(modeling),"rows"=>length(values),
        "missing"=>count(ismissing,values),"applied"=>apply,"suppressed"=>suppressed,
        "preview"=>[Dict("row"=>i,"value"=>ismissing(values[i]) ? nothing : values[i]) for i in 1:min(length(values),12)])
end
