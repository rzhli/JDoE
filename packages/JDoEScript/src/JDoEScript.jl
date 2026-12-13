"""
    JDoEScript

Scripting layer. The recorder turns the operations a session performed into
runnable script text ("script everything": every platform carries its own
statements in `AnalysisReport`, and the recorder adds the surrounding session
statements). On top of the recorder, the P5 core implements the script
language itself: `parse_script` (statement grammar on the JDoEData formula
lexer: assignments, `<<` message sends, lists `{}`, matrices `[]`,
`If` / `For` / `While` / `Function`, `Expr` / `Eval` quoting) and
`run_script` (tree-walking interpreter with the reference's distribution
functions and list utilities, reusing the formula function registry for
math, strings and formatting). Platform commands (script text →
`JDoEPlatforms`) build on this core. Nothing is ever run through
`Base.eval`.
"""
module JDoEScript

using JDoECore
using JDoEData
using JDoEData: FormulaEnv
using JDoEPlatforms
using JDoEStats
using Distributions: Normal, TDist, FDist, Chisq, Binomial, Poisson, Beta, Gamma,
                     cdf, pdf, quantile
using Random

include("recorder.jl")
include("emit.jl")
include("parser.jl")
include("builtins.jl")
include("eval.jl")
include("api.jl")
include("commands.jl")

export ScriptRecorder, new_recorder, record_open!, record_statement!,
       record_report!, to_script, script_header, script_string,
       parse_script, run_script, ScriptEnv, ScriptCode, ScriptFunction

end # module
