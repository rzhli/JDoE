# ---------------------------------------------------------------------------
# Script API
# ---------------------------------------------------------------------------

"""
    run_script(text; env = ScriptEnv(), table = nothing) -> Vector{Any}

Parse and execute script `text` and return the value of every top-level
statement, in order. `table` (a `JDoEData.DataTable`) becomes the current
data table. Statement values follow the interpreter: assignments return the
assigned value, platform commands (once wired) their report, `If`/`For`/
`While` return missing.
"""
function run_script(text::AbstractString;
                    env::ScriptEnv = ScriptEnv(),
                    table::Union{Nothing,DataTable} = nothing)
    table === nothing || (env.table = table)
    src = String(text)
    e, spans = parse_script_spans(src)
    empty!(env.spans)
    for (k, v) in spans
        env.spans[k] = v
    end
    env.src = src
    stmts = e isa Expr && e.head === :block ? e.args : Any[e]
    out = Any[]
    for s in stmts
        push!(out, evaluate_script(s, env))
    end
    return out
end
