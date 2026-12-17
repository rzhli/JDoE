# ---------------------------------------------------------------------------
# Script emission helpers
# ---------------------------------------------------------------------------

"""
    script_string(s) -> String

Quote a Julia string as a script string literal, escaping backslashes and
double quotes.
"""
function script_string(s::AbstractString)
    io = IOBuffer()
    print(io, '"')
    for c in s
        if c == '"'
            print(io, "\\\"")
        elseif c == '\\'
            print(io, "\\\\")
        else
            print(io, c)
        end
    end
    print(io, '"')
    return String(take!(io))
end

"""
    script_header(prelude = "// QingFeng script") -> String

Header emitted at the top of recorded scripts.
"""
script_header(prelude::AbstractString = "// QingFeng script") = String(prelude)

"""
    to_script(rec; header = script_header()) -> String

Render the recorded statements as a runnable script.
"""
function to_script(rec::ScriptRecorder; header::AbstractString = script_header())
    io = IOBuffer()
    isempty(header) || (println(io, header); println(io))
    for line in rec.lines
        println(io, line)
    end
    return String(take!(io))
end

to_script(lines::AbstractVector{<:AbstractString}; kwargs...) =
    to_script(ScriptRecorder(String.(lines)); kwargs...)
