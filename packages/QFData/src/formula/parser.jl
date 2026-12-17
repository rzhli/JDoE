# ---------------------------------------------------------------------------
# Formula parser → Julia `Expr` tree
#
# The AST mirrors the reference language's own homoiconic representation:
# every operation is `Head(args…)`. Infix operators are canonicalized to their
# function heads (`a + b` → `Expr(:call, :add, a, b)`) exactly as the reference
# does internally (users never write `Add(…)`; the samples confirm it).
#
# Node forms:
#   literal           Float64 | String | missing
#   name              Symbol (normalized: lowercase, no spaces)
#   Expr(:col, name)  column reference, exact column name
#   Expr(:call, head::Symbol, args…)
#   Expr(:index, base, i…)
#   Expr(:list, items…)
#   Expr(:block, stmts…)      `;`-separated sequence
#
# The tree is data only; it is evaluated by `evaluate` and never by Base.eval.
# ---------------------------------------------------------------------------

const _INFIX = Dict{String,Tuple{Symbol,Int,Bool}}(   # text => (head, binding power, right-assoc)
    "="  => (:assign, 1, true),
    "|"  => (:or, 2, false),
    "&"  => (:and, 3, false),
    "==" => (:equal, 4, false), "!=" => (:notequal, 4, false),
    "<"  => (:less, 4, false),  "<=" => (:lessorequal, 4, false),
    ">"  => (:greater, 4, false), ">=" => (:greaterorequal, 4, false),
    "||" => (:concat, 5, false),
    "+"  => (:add, 6, false), "-" => (:subtract, 6, false),
    "*"  => (:multiply, 7, false), "/" => (:divide, 7, false),
    "^"  => (:power, 9, true),
)
const _PREFIX_BP = 8   # unary minus and `!` bind tighter than `*` but looser than `^`

mutable struct _Parser
    toks::Vector{Token}
    pos::Int
end

_peek(p::_Parser) = p.toks[p.pos]
_advance!(p::_Parser) = (t = p.toks[p.pos]; p.pos += 1; t)

function _expect!(p::_Parser, kind::Symbol, what::AbstractString)
    t = _peek(p)
    t.kind === kind || throw(ArgumentError(
        "Expected $what at position $(t.pos), found " *
        (t.kind === :eof ? "end of formula" : "'$(t.text)'") * "."))
    return _advance!(p)
end

"""
    parse_formula(text) -> Union{Expr,Symbol,Float64,String,Missing}

Parse formula text into its expression tree. Throws `ArgumentError` with a
position on malformed input.
"""
function parse_formula(text::AbstractString)
    p = _Parser(tokenize(text), 1)
    _peek(p).kind === :eof && throw(ArgumentError("The formula is empty."))
    e = _parse_sequence(p)
    t = _peek(p)
    t.kind === :eof || throw(ArgumentError("Unexpected '$(t.text)' at position $(t.pos)."))
    return e
end

const _SEQ_TERMINATORS = (:rparen, :rbrace, :rbracket, :comma, :eof)

function _parse_sequence(p::_Parser)
    exprs = Any[_parse_expr(p, 0)]
    while _peek(p).kind === :semicolon
        _advance!(p)
        _peek(p).kind in _SEQ_TERMINATORS && break      # trailing `;`
        push!(exprs, _parse_expr(p, 0))
    end
    return length(exprs) == 1 ? exprs[1] : Expr(:block, exprs...)
end

function _parse_expr(p::_Parser, minbp::Int)
    lhs = _parse_prefix(p)
    while true
        t = _peek(p)
        if t.kind === :lbracket
            _advance!(p)
            idx = _parse_args(p, :rbracket, "']'")
            lhs = Expr(:index, lhs, idx...)
            continue
        end
        t.kind === :op || break
        haskey(_INFIX, t.text) || break
        head, bp, rassoc = _INFIX[t.text]
        bp < minbp && break
        _advance!(p)
        rhs = _parse_expr(p, rassoc ? bp : bp + 1)
        lhs = Expr(:call, head, lhs, rhs)
    end
    return lhs
end

function _parse_args(p::_Parser, close::Symbol, what::AbstractString)
    args = Any[]
    if _peek(p).kind === close
        _advance!(p)
        return args
    end
    while true
        push!(args, _parse_sequence(p))
        t = _peek(p)
        if t.kind === :comma
            _advance!(p)
        elseif t.kind === close
            _advance!(p)
            return args
        else
            throw(ArgumentError("Expected ',' or $what at position $(t.pos), found " *
                                (t.kind === :eof ? "end of formula" : "'$(t.text)'") * "."))
        end
    end
end

function _parse_prefix(p::_Parser)
    t = _advance!(p)
    k = t.kind
    if k === :number || k === :string || k === :missing
        return t.value
    elseif k === :colref
        return Expr(:col, t.value)
    elseif k === :name
        if _peek(p).kind === :lparen
            _advance!(p)
            args = _parse_args(p, :rparen, "')'")
            return Expr(:call, normalize_name(t.text), args...)
        end
        return normalize_name(t.text)
    elseif k === :lparen
        e = _parse_sequence(p)
        _expect!(p, :rparen, "')'")
        return e
    elseif k === :lbrace
        return Expr(:list, _parse_args(p, :rbrace, "'}'")...)
    elseif k === :lbracket
        throw(ArgumentError("Matrix literals ('[ ]' at position $(t.pos)) are not supported yet."))
    elseif k === :op && t.text == "-"
        return Expr(:call, :minus, _parse_expr(p, _PREFIX_BP))
    elseif k === :op && t.text == "!"
        return Expr(:call, :not, _parse_expr(p, _PREFIX_BP))
    elseif k === :eof
        throw(ArgumentError("Unexpected end of formula."))
    end
    throw(ArgumentError("Unexpected '$(t.text)' at position $(t.pos)."))
end
