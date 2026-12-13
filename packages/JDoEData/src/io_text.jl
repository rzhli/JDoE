# ---------------------------------------------------------------------------
# File URLs coming from GUI file dialogs
# ---------------------------------------------------------------------------

"""
    url_to_path(s) -> String

Convert a `file://` URL into a local path,
decoding percent-escapes such as `%20`. Plain paths are returned unchanged
(apart from trimming whitespace).
"""
function url_to_path(s::AbstractString)
    str = String(strip(s))
    startswith(str, "file://") || return str
    p = percent_decode(str[length("file://")+1:end])
    # file:///C:/dir/file.csv -> C:/dir/file.csv
    occursin(r"^/[A-Za-z]:", p) && (p = p[2:end])
    return p
end

function percent_decode(s::AbstractString)
    bytes = Vector{UInt8}(codeunits(String(s)))
    out = UInt8[]
    i = 1
    n = length(bytes)
    while i <= n
        b = bytes[i]
        if b == UInt8('%') && i + 2 <= n
            v = tryparse(UInt8, String(bytes[i+1:i+2]); base = 16)
            if v !== nothing
                push!(out, v)
                i += 3
                continue
            end
        end
        push!(out, b)
        i += 1
    end
    return String(out)
end
