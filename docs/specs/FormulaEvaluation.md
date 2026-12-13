# Formula Evaluation — specification (P1, item 3)

Status: **architecture (a) chosen and implemented** (2026-10-31; the user
delegated the choice with the criterion "closest to the reference
implementation, most natural in Julia"). The reference formula language *is*
its scripting language: formulas are stored as script text and evaluated by
the same interpreter with a row context, and that language is homoiconic —
in the 121 sample scripts `Expr(` appears 371×, `Substitute(` 91×, `Parse(`
89×, `Eval(` 88×, `Eval List(` 49×, `Name Expr(` 26×, while operator
function-forms (`Add(`, `Multiply(`) appear 0× (Observed). Julia's `Expr` is
the native homoiconic head+args tree, so the AST is built from Julia `Expr`
nodes (`Expr(:call, :add, a, b)`, `Expr(:col, "name")`, `Expr(:list, …)`),
heads normalized like reference names (case- and space-insensitive), and
evaluated by a tree-walking interpreter — never by `Base.eval`. Code:
`packages/JDoEData/src/formula/{lexer,parser,evaluator,functions,api}.jl`.
Evidence tags as in the build plan: *Observed* = read from the reference
tree; *Inferred* = engineering judgment.

## 1. Evidence: what formulas actually contain (Observed)

342 `Formula( … )` bodies extracted with balanced-parenthesis matching from
7 `.jsl` samples and 100 `.jmp` sample tables (a 400-byte-window scan was
discarded because it bled into adjacent platform scripts).

| category          | functions (count)                                                                 |
|-------------------|-----------------------------------------------------------------------------------|
| control           | `If` 51, `Match` 16, `IfMZ` 13, `MatchMZ` 9, `While` 2                              |
| row context       | `Row` 47, `N Row` 17, `Col Sequence` 2, `Lag` (seen in scripts)                     |
| math              | `Log` 26, `Exp` 24, `Sqrt` 15, `ArcSinH` 6, `Modulo` 4, `Floor` 4, `Pi` 4, `TanH` 3, `Round` 2 |
| random            | `Random Uniform` 46, `Random Normal` 14, `Random Weibull` 5                         |
| missing values    | `Is Missing` 20, `Empty` 9                                                          |
| column aggregates | `Col Standardize` 15, `Summation` 11, `Count` 12, `Mean` 10, `Col Quantile` 7, `Col Sum` 4, `Max` 4 |
| strings           | `Char` 13, `Word` 7, `Num` 5, `Format` 2                                            |
| dates             | `Year` 4, `Date MDY` 2, `Week Of Year` 2, `Quarter`                                 |
| scoping / fitting | `Local` 10, `Parameter` 9 (Nonlinear platform models)                               |
| distributions     | `Normal Distribution` 2, `t Density`, `Beta/Gamma/Weibull Density` 3 each           |
| row-state colors  | `Combine States` 3, `Hue State` 3                                                   |

Excluded as regex false positives (column names, not functions): `Name` 26,
`Weight` 7, `Height` 7, `Biceps` 3, `Profits` 2.

Operators by frequency: `-` 595, `*` 578, `+` 406, `|` 143, `/` 137, `^` 125,
`[ ]` 70 (indexing/matrices), `==` 66, `!` 63, `<=` 26, `<` 23, `{ }` 20
(lists), `>=` 13, `>` 12, `&` 4.

Real bodies (verbatim):

```
12 - :hue            -:disagree           Log(:Dose)          100 / :Speed
-:"-neutral"n        Word(1, :Time)       Year(:Date)         :BP PM - :BP AM
:Asleep - :Awake     t Density(:X, 5)     Quarter(:Date)
```

## 2. Grammar facts the parser must honour (Observed)

* **Identifiers may contain spaces and need not start uppercase**: `N Row`,
  `Col Standardize`, `Random Uniform`, `t Density`. Whitespace inside a name
  is not significant (`OutputTableName` ≡ `Output Table Name`), so the lexer
  joins words up to the `(` and normalizes spaces for lookup.
* **Column references**: `:name`, `:name with spaces` (bare), or
  `:"any text"n` for names JSL cannot read bare.
* Calls `F( a, b )`, infix `+ - * / ^`, comparison `== != < <= > >=`,
  boolean `& | !`, unary minus, lists `{ … }`, indexing/matrices `[ … ]`,
  assignment `=` inside `Local( {x = …}, body )` and `Parameter`.
* Missing propagates through arithmetic and comparisons. `IfMZ` / `MatchMZ`
  (Observed, reference help text): "IfMZ() is equivalent to If() where
  missing values for evaluated *condition* arguments are treated as zero";
  "MatchMZ() behaves the same as Match(), except that missing values are
  treated as 0". So MZ acts on the condition / matched value, not the result.
* The missing-value literal is `.` (Observed: `MatchMZ(:Cheese, "A", -0.8622, …, .)`).

### Observed argument shapes

```
If( c1, r1, c2, r2, …, else )            If( :sex == "F", 2, 1 )
Match( x, v1, r1, v2, r2, …, else )      MatchMZ( :shade, -2, 0, -1, 16, 0, 1, 1, 32, 2, 2 )
Summation( i = 1, nrow, :Height[i] > mean )          // loop var assigned in arg 1, :col[i] indexes a column by row
Local( {j}, Summation( j = 1, 5, Random Uniform() ^ 4 ) )
Col Quantile( :z, 0.5 )   Col Standardize( :weight )   Word( 2, :Name )   Word( 1, s, "." )
Format( x, "Best", 10 )   Format( x, "Fixed Dec", d )  Random Uniform( lo, hi )   Random Normal( mu, sigma )
Modulo( :year, :Period )  Round( x, 2 )   Char( x )   Num( s )   Is Missing( v )   Empty()
```

## 3. Where formulas run (Inferred, from the data model)

1. `Formula` column property: `add_formula_column!(dt, name, "text")` creates
   a column whose values are `evaluate_formula(dt, "text")`; the text is
   stored (already the case) and re-evaluated on demand (`refresh_formulas!`).
2. `select_where!(dt, "text")` — the text *is* the recorded script. The
   Julia-predicate + `script=` method remains for programmatic callers.
3. Later: `Subset( Rows( … ) )` conditions, P5 script layer (same parser).

## 4. Evaluator options

| | (a) JSL-subset parser + tree-walking evaluator | (b) transpile to Julia `Expr` + `Base.eval` | (c) existing package |
|---|---|---|---|
| JSL syntax (`If(c,a,b)`, `:col`, spaced names) | native | still needs the same front-end | none implements JSL |
| safety / scope | no `eval`; values confined to the evaluator | evaluates file-supplied text; world-age & global-scope issues | — |
| latency | interpret per row (fine for tables) | per-formula compile | — |
| reuse by P5 scripting | **same grammar and value domain** | front-end reusable, back-end not | — |
| dependencies | none | none | `DynamicExpressions.jl` is numeric-only (no strings/missing/control flow); `Symbolics.jl` is symbolic algebra, heavy; `JuliaSyntax`/`Tokenize` parse Julia, not JSL |

**Recommendation: (a).** (c) collapses into (a) or (b) because no Julia
package speaks this formula language; (b) keeps the parser cost and adds
`eval`'s downsides. The build plan already assumes formulas and the P5
interpreter share a design.

### Scope of the first cut (census-driven)

* **Tier 1 (ship now)**: operators above; `If IfMZ Match MatchMZ`;
  `Is Missing Empty`; `Row N Row Lag Col Sequence`; `Log Exp Sqrt Abs Floor
  Ceiling Round Modulo Power Pi ArcSinH TanH`; column aggregates `Col Mean
  Col Std Dev Col Min Col Max Col Sum Col N Col Quantile Col Standardize
  Summation` and n-ary `Mean Max Min Sum Count`; strings `Char Num Word
  Format(basic) Concat ||`; `Local`; `Random Uniform Random Normal Random
  Weibull` taking an explicit RNG so results are reproducible (build plan
  rule 4).
* **Tier 2 (additive, later)**: dates (`Year Quarter Date MDY Week Of Year`),
  distribution functions (via Distributions.jl), `Parameter` (Nonlinear
  platform), `While`, matrix algebra, row-state color functions.
  A function registry keeps Tier 2 additive.

## 5. API (Inferred)

```julia
parse_formula(text) -> FormulaExpr                # AST; ArgumentError on bad syntax
evaluate_formula(dt, text; rng = Random.default_rng()) -> AbstractVector
add_formula_column!(dt, name, text; rng) -> String # column + Formula property; statement
refresh_formulas!(dt) -> DataTable                 # re-evaluate every Formula column
select_where!(dt, text::AbstractString) -> String  # text is the script
list_formula_functions() -> Vector{String}
```

Package placement: `JDoEData/src/formula/` (lexer, parser, evaluator,
functions). P5's `JDoEScript` will import the parser from here rather than
the reverse, preserving the dependency direction.

## 6. Tests

* Golden formulas from §1 on constructed tables: `Log(:Dose)`,
  `:BP PM - :BP AM`, `100 / :Speed`, `-:"-neutral"n`, `Word(1, :Time)`,
  `If(:age > 14, "old", "young")`, `IfMZ(:x, 1)` with missing,
  `Col Standardize(:height)` (mean 0, sd 1), `Summation(i = 1, 3, i)`,
  `Row()`/`N Row()`, `Lag(:x, 1)` → missing on row 1.
* Precedence: `2 + 3 * 4 ^ 2 == 50`, unary minus, `!` vs comparison.
* Missing propagation: `:x + 1` with missing → missing; `Is Missing`.
* Reproducibility: same seed ⇒ identical `Random Uniform()` column.
* Error paths: unknown function, unknown column, unbalanced parens, wrong arity.
* Round-trip: a formula column survives `.jdoe` save/load and `refresh_formulas!`.
* Bigclass: `If(:age > 14, 1, 0)` sums to 13.

Verified 2026-10-31: 131 formula assertions in
`packages/JDoEData/test/runtests.jl` (JDoEData suite 484/484 green).
