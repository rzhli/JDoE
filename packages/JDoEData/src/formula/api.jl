# ---------------------------------------------------------------------------
# Formula API on tables
# ---------------------------------------------------------------------------

"""
    evaluate_formula(dt, text; rng = Random.default_rng()) -> AbstractVector

Evaluate formula `text` once per row of `dt` and return the column of results.
The result eltype is as narrow as the values allow. Random functions draw
from `rng`, so the same seed reproduces the same column.
"""
function evaluate_formula(dt::DataTable, text::AbstractString;
                          rng::Random.AbstractRNG = Random.default_rng())
    expr = parse_formula(text)
    _formula_dependencies(dt, expr)
    env = FormulaEnv(dt; rng = rng)
    n = n_rows(dt)
    out = Vector{Any}(undef, n)
    for i in 1:n
        env.row = i
        empty!(env.scopes); push!(env.scopes, Dict{Symbol,Any}())
        out[i] = evaluate(expr, env)
    end
    return n == 0 ? Any[] : map(identity, out)
end

# Validate references and callable names even for a table with no rows. The
# expression is data, never Julia code. Dependencies also drive recalculation.
function _formula_dependencies(dt::DataTable, expr)
    names = Set{String}()
    function visit(node)
        node isa Expr || return
        if node.head === :col
            name = String(node.args[1])
            has_column(dt, name) || throw(ArgumentError("Unknown column ':$name'."))
            push!(names, name)
        elseif node.head === :call
            head = node.args[1]
            (head in _SPECIAL_FORMS || haskey(_FUNCTIONS, head)) ||
                throw(ArgumentError("Unknown function '$(_display_name(head))'."))
            foreach(visit, node.args[2:end])
        else
            foreach(visit, node.args)
        end
    end
    visit(expr)
    names
end

function _formula_storage(values, kind::Symbol, name::AbstractString)
    if kind === :Numeric
        all(v -> ismissing(v) || v isa Real, values) ||
            throw(ArgumentError("Formula for '$name' must return numeric values or missing."))
        return Union{Missing,Float64}[ismissing(v) ? missing : Float64(v) for v in values]
    elseif kind === :Character
        all(v -> ismissing(v) || v isa AbstractString, values) ||
            throw(ArgumentError("Formula for '$name' must return character values or missing. Use Char() to convert numbers."))
        return Union{Missing,String}[ismissing(v) ? missing : String(v) for v in values]
    end
    return values
end

"""
    add_formula_column!(dt, name, text; rng) -> String

Add a column computed from `text` and store the text as its `Formula`
property. Returns the recorded statement
`Data Table( … ) << New Column( "name", Formula( text ) );` (Observed form).
"""
function add_formula_column!(dt::DataTable, name::AbstractString, text::AbstractString;
                             rng::Random.AbstractRNG = Random.default_rng())
    has_column(dt, name) &&
        throw(ArgumentError("Column $(name) already exists in table $(dt.name)."))
    data = evaluate_formula(dt, text; rng = rng)
    add_column!(dt, Column(name, data; properties = [Formula(String(text))]))
    return "$(_ref(dt)) << New Column( $(_quote(name)), Formula( $(strip(text)) ) );"
end

"""
    refresh_formulas!(dt; rng) -> DataTable

Re-evaluate every column that carries a `Formula` property in dependency order.
References to later columns are supported. Unknown references, cycles and
invalid result types fail before publishing any recalculated columns.
"""
function refresh_formulas!(dt::DataTable; rng::Random.AbstractRNG = Random.default_rng())
    get(dt.metadata, "suppress_formulas", false) === true && return dt
    formulas = Dict{String,String}()
    dependencies = Dict{String,Set{String}}()
    for c in dt.columns
        f = get_property(c, Formula)
        f === nothing && continue
        text = f.expr isa AbstractString ? String(f.expr) : string(f.expr)
        formulas[c.name] = text
        dependencies[c.name] = _formula_dependencies(dt, parse_formula(text))
    end
    isempty(formulas) && return dt
    order = String[]
    visiting = Set{String}()
    visited = Set{String}()
    function visit(name)
        name in visited && return
        name in visiting && throw(ArgumentError("Circular formula reference involving '$name'."))
        push!(visiting, name)
        for dependency in dependencies[name]
            haskey(formulas, dependency) && visit(dependency)
        end
        delete!(visiting, name)
        push!(visited, name)
        push!(order, name)
    end
    foreach(c -> haskey(formulas, c.name) && visit(c.name), dt.columns)
    staged = deepcopy(dt)
    for name in order
        i = findfirst(c -> c.name == name, staged.columns)
        c = staged.columns[i]
        values = evaluate_formula(staged, formulas[name]; rng)
        data = _formula_storage(values, c.data_type, name)
        staged.columns[i] = Column(c.name, data, c.modeling_type, c.data_type, c.properties)
    end
    dt.columns = staged.columns
    return dt
end

"""
    select_where!(dt, text::AbstractString; rng) -> String

Select the rows where formula `text` is non-zero; the text is the recorded
script (`Select Where( text )`, Observed). Missing counts as not selected.
"""
function select_where!(dt::DataTable, text::AbstractString;
                       rng::Random.AbstractRNG = Random.default_rng())
    vals = evaluate_formula(dt, text; rng = rng)
    sel = falses(n_rows(dt))
    for (i, v) in enumerate(vals)
        t = _truth(v)
        t === true && (sel[i] = true)
    end
    dt.row_states.selected = sel
    return "$(_ref(dt)) << Select Where( $(strip(text)) );"
end
