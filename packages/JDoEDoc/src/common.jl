# ---------------------------------------------------------------------------
# Shared helpers for the document formats: document headers, AST walking and
# source-span slicing (opaque boxes are preserved verbatim), whitespace
# normalization for the journal's U+2028 separators.
# ---------------------------------------------------------------------------

_doc_header(kind::AbstractString) = "// JDoE " * kind * " " * string(pkgversion(@__MODULE__))

_chead(x) = x isa Expr && x.head === :call ? x.args[1]::Symbol : nothing
_cargs(x) = x isa Expr && x.head === :call ? x.args[2:end] : Any[]

function _first_call(args, name::Symbol)
    for a in args
        _chead(a) === name && return a
    end
    return nothing
end

_arg_at(call, i::Int) = (a = _cargs(call); 1 <= i <= length(a) ? a[i] : nothing)

# depth-first search for a call with a given normalized head
function _find_call(x, name::Symbol)
    x isa Expr || return nothing
    _chead(x) === name && return x
    for a in x.args
        r = _find_call(a, name)
        r === nothing || return r
    end
    return nothing
end

function _norm_doc_text(text)
    s = lstrip(String(text), '\ufeff')          # journals carry a UTF-8 BOM
    return _ls_normalize(s)
end

# The journal format separates display-tree segments with U+2028/U+2029.
# Outside strings a separator stands for the comma the reference sometimes
# omits (`...fontstyle(0),) ␈ )sub( ...`), but it also follows every opening
# bracket and precedes closers, so it is emitted only where a separator is
# missing; a closing bracket glued to a name (`)sub(`) also gets one. Inside
# strings the separator becomes a newline. Comments are copied through and
# do not count as content.
function _ls_normalize(s::AbstractString)
    cs = collect(s)
    n = length(cs)
    io = IOBuffer()
    last_sig = nothing
    depth = 0
    i = 1
    while i <= n
        c = cs[i]
        if c == '"'
            print(io, c)
            i += 1
            while i <= n
                cc = cs[i]
                if cc == '\\' && i < n
                    if cs[i + 1] == '!' && i + 1 < n
                        print(io, cc, cs[i + 1], cs[i + 2])
                        i += 3
                    elseif cs[i + 1] == '['
                        # \[ ... ]\ literal section: copy it verbatim
                        print(io, cc, cs[i + 1])
                        i += 2
                        while i <= n && !(cs[i] == ']' && i < n && cs[i + 1] == '\\')
                            (cs[i] == ' ' || cs[i] == ' ') ? print(io, '\n') : print(io, cs[i])
                            i += 1
                        end
                        if i <= n
                            print(io, ']', '\\')
                            i += 2
                        end
                    else
                        print(io, cc, cs[i + 1])
                        i += 2
                    end
                    continue
                elseif cc == '"'
                    print(io, cc)
                    i += 1
                    break
                elseif cc == '\u2028' || cc == '\u2029'
                    print(io, '\n')
                    i += 1
                    continue
                end
                print(io, cc)
                i += 1
            end
            last_sig = '"'
        elseif c == '/' && i < n && cs[i + 1] == '*'
            while i <= n
                print(io, cs[i])
                if cs[i] == '*' && i < n && cs[i + 1] == '/'
                    print(io, '/')
                    i += 2
                    break
                end
                i += 1
            end
        elseif c == '/' && i < n && cs[i + 1] == '/'
            while i <= n && cs[i] != '\n'
                print(io, cs[i])
                i += 1
            end
            println(io)
            i += 1
        elseif c == '\u2028' || c == '\u2029'
            if depth == 0
                print(io, '\n')          # a break between top-level boxes
                last_sig = nothing
            elseif !(last_sig === nothing || last_sig == '(' || last_sig == '{' ||
                     last_sig == '[' || last_sig == ',')
                print(io, ',')
                last_sig = ','
            end
            i += 1
        elseif c == ','
            # keep a literal comma only where a separator is actually needed
            if !(last_sig === nothing || last_sig == '(' || last_sig == '{' ||
                 last_sig == '[' || last_sig == ',')
                print(io, ',')
                last_sig = ','
            end
            i += 1
        else
            print(io, c)
            if c == '(' || c == '{' || c == '['
                depth += 1
            elseif c == ')' || c == '}' || c == ']'
                depth = max(0, depth - 1)
            end
            if (c == ')' || c == '}' || c == ']') && i < n &&
               (isletter(cs[i + 1]) || cs[i + 1] == '_')
                print(io, ", ")
                last_sig = ','
            else
                isspace(c) || (last_sig = c)
            end
            i += 1
        end
    end
    return String(take!(io))
end

# Re-parseable reconstruction of a node outside the modeled subset: calls use
# their source span when available (names come out normalized, which parses
# back to the same symbol); everything else is rebuilt from the tree.
function _node_text(x, src::String, spans)
    return _expr_text(x, src, spans)
end

function _expr_text(x, src::String, spans)
    x isa Expr || return _atom_text(x)
    h = x.head
    if h === :call
        if x.args[1] === :assign && length(x.args) == 3
            lhs = x.args[2]
            return (lhs isa Symbol ? String(lhs) : _expr_text(lhs, src, spans)) *
                   " = " * _expr_text(x.args[3], src, spans)
        end
        spc = get(spans, x, nothing)
        spc !== nothing &&
            return String(x.args[1]) * "( " * strip(String(src[spc])) * " )"
        return String(x.args[1]) * "( " *
               join((_expr_text(a, src, spans) for a in x.args[2:end]), ", ") * " )"
    elseif h === :assign || h === :(=)
        return _expr_text(x.args[1], src, spans) * " = " *
               _expr_text(x.args[2], src, spans)
    elseif h === :apply
        return _expr_text(x.args[1], src, spans) * "( " *
               join((_expr_text(a, src, spans) for a in x.args[2:end]), ", ") * " )"
    elseif h === :send
        return _expr_text(x.args[1], src, spans) * " << " * _expr_text(x.args[2], src, spans)
    elseif h === :message
        return "<< " * _expr_text(x.args[1], src, spans)
    elseif h === :block
        return join((_expr_text(a, src, spans) for a in x.args), "; ")
    elseif h === :col
        x.args[1] isa AbstractString &&
            return ":Name( " * JDoEScript.script_string(x.args[1]) * " )"
        return ":" * String(x.args[1])
    elseif h === :list
        return "{ " * join((_expr_text(a, src, spans) for a in x.args), ", ") * " }"
    elseif h === :index
        return _expr_text(x.args[1], src, spans) * "[ " *
               join((_expr_text(a, src, spans) for a in x.args[2:end]), ", ") * " ]"
    end
    return sprint(show, x)
end

_atom_text(x::AbstractString) = JDoEScript.script_string(x)
_atom_text(x::Symbol) = String(x)
_atom_text(::Missing) = "."
_atom_text(x) = sprint(show, x)

# Parse a document: returns (expr, spans, source).
function _parse_doc(text::AbstractString)
    src = _norm_doc_text(text)
    e, spans = JDoEScript.parse_script_spans(src)
    root = e isa Expr && e.head === :block && length(e.args) == 1 ? e.args[1] : e
    return root, src, spans
end

# The single statement list of a call argument (our parser folds `a; b` into
# one `Expr(:block)` argument).
function _stmt_list(one)
    return one isa Expr && one.head === :block ? one.args : Any[one]
end

# Read a document file. Zip-packed projects (PK magic) keep their document
# text in the `project.jsl` entry; callers pass the entry they need.
function _zip_entry(bytes::Vector{UInt8}, name::AbstractString)
    r = ZipArchives.ZipReader(bytes)
    e = ZipArchives.zip_readentry(r, name)
    return e isa Tuple ? e[1] : e
end

function _read_doc_text(path::AbstractString; zip_entry::Union{Nothing, AbstractString} = nothing)
    bytes = read(path)
    if length(bytes) >= 2 && bytes[1] == 0x50 && bytes[2] == 0x4b
        zip_entry === nothing && throw(ArgumentError(basename(String(path)) *
            " is a zip-packed document; pass the entry name to read it."))
        return String(_zip_entry(bytes, zip_entry))
    end
    return String(bytes)
end
