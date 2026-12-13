# Script layer (P5) — `JDoEScript`: the script language and platform replay

The reference workbench is script-driven ("script everything"): every
operation can be recorded as script text (`AnalysisReport.script`, table
`"Source"` scripts) and the recorded text runs back to the same result. P0
shipped the recorder; P5 ships the other half in `JDoEScript` —
`parse_script` (the statement grammar, built on the JDoEData formula lexer)
and `run_script` (the tree-walking interpreter), plus the platform command
dispatch that parses the recorded launch grammar back into `run_platform`.
The reference's *own* script corpora (`Samples/Scripts`,
`Resources/Builtins`, the Calculators) supply the language surface. GUI
constructors and string meta-programming are deferred (see the end). Where
the installed tree is silent the choice is marked *Inferred*.

## 1. Language core

### Evidence (Observed)

- Constructs across the corpora: assignment; `<<` message send (the core
  syntax: `dt << Select Where(...)`, `tb1 << Set Text(...)`, `gb << Reshow`);
  `{ }` lists; `If` / `For` / `While`; `Function( { args }, body )` with
  `Return`; `Expr(...)` quoting with `Eval` / `Eval List`; `Choose`, `N
  Items`, `J( r, c, v )`, `Throw`, `Wait`; the `For( i = 1, i <= n, i++, … )`
  increment idiom; trailing commas in argument lists (`List( a, b, )`).
- Names: multi-word, case- and space-insensitive; the reference's own menu
  items force digit words ("Rule 1 2S"), apostrophes ("Student's t",
  "Cronbach's Alpha", "Kendall's Tau", "Hotelling's T Square Test"), hyphens
  ("Newman-Keuls", "Leave-One-Out", "D-Optimal") and `%` ("Total %").
- Distribution-function census (Builtins + Calculators + Samples, by use
  count): Normal Quantile (99), t Distribution (81), Normal Distribution
  (64), Binomial Distribution (62), t Quantile (43), t Density (31), Normal
  Density (26), Poisson Distribution (16), F Quantile (10), F Distribution,
  Poisson Quantile, ChiSquare Quantile, Beta Density, Gamma Density.
  Argument orders Observed in the OCCurve / power builtins:
  `Binomial Distribution( k, n, p )`, `Poisson Distribution( x, lambda )`,
  `Normal Distribution( x, mean, sd )`, `Normal Quantile( p[, mean, sd] )`,
  `F Quantile( p, df1, df2 )`.
- Platform launch grammar (the corpus the P3 emitters produce): command heads
  `Distribution( Continuous Distribution( … ) )`,
  `Oneway | Bivariate | Contingency | Logistic( Y( … ), X( … ), … )` (Fit Y
  by X by modeling type), `Fit Model( Y( … ), Effects( … ),
  Personality( "…" ), Run( … ) )`, `Multivariate( … )` (also the Correlation
  form `Multivariate( Y( … ), Correlation Matrix( 1 ) )`),
  `Principal Components( … , "on Correlations" )`, `Factor Analysis( … )`,
  `Discriminant( … )`, `Hierarchical Cluster( … )`, `K Means Cluster( … )`,
  `Partial Least Squares( … )`, `Control Chart( Chart Col( :y, XBar, R ), … )`,
  `Pareto Plot( … )`, `Partition( … , Initial Splits( … ) )`, the Survival
  family (`Survival`, `Life Distribution`, `Fit Life by X`,
  `Recurrence Analysis`, `Reliability Growth`, `Degradation`,
  `Reliability Forecast`), `Fit Model( …, Run( Profiler( … ) | Contour
  Profiler( … ) ) )`, and `DOE( <kind>, { Add Response(…), Add Factor(…),
  Add Term(…), directives…, Make Table } )` whose second recorded statement
  is the design's Model script.
- Grammar quirks handled explicitly (all Observed): menu items containing
  commas split one argument into two (`Each Pair, Student's t( 1 )`,
  `All Pairs, Tukey HSD( 1 )`, `With Best, Hsu MCB( 1 )`, `With Control,
  Dunnett's( 1 )`); `Means/Anova( 1 )` parses as a division; `<<Fit
  Lognormal` / `<<Set Scale( Nonparametric )` are message arguments;
  `Rule 1 2S( 1 )` is one multi-word name; negative literals come back as
  `minus(x)` expressions.

### Decisions (Inferred where the tree is silent)

- **Lexing.** The formula lexer is reused (`JDoEData.tokenize(src; newlines)`)
  with a script mode that adds: line breaks as statement separators
  (equivalent to `;`; runs collapse), the `<<` operator, and the name
  characters above (`'`, `%`, hyphens between letters, digit-starting
  continuation words). Formula behavior is byte-identical (`script = false`).
- **AST.** The same data-only Julia `Expr` tree the formula layer uses
  (`:call`, `:assign`, `:col`, `:block`, `:index`, `:list`), plus
  `Expr(:send, obj, rhs)` for `<<` and `Expr(:message, rhs)` for `<<Name`
  arguments. Nothing runs through `Base.eval`.
- **Values.** Float64 | String | missing | list (`Vector{Any}`) | matrix
  (`Matrix{Float64}`, missing-filled on request) | `DataTable` |
  `AnalysisReport` | `ScriptCode` (via `Expr(...)`) | `ScriptFunction`
  (closures). Comparisons yield 1.0 / 0.0; conditions test non-zero; missing
  propagates (Inferred; the formula conventions).
- **Evaluation.** `If` is lazy; `For` / `While` support `Break` /
  `Continue`; closures bind lexically (assignment goes to the nearest
  existing name, else the function scope, else globals); `Expr` /
  `Eval` / `Eval List` quote and evaluate; `Choose` evaluates only the
  chosen arm. Messages: tables answer `New Column` (with `Formula( … )`,
  reusing `add_formula_column!` on the parsed source span),
  `Select Where` (likewise `select_where!`), `Get Name` / `Get N Rows` /
  `Get Column Names`; reports answer `Get Script`. Everything else raises an
  error naming the unsupported message — no silent skips.
- **Builtins.** The distribution functions above (via Distributions.jl; the
  JSL argument orders are kept), `Choose`, `List`, `N Items`, `J` (with
  missing fill), `Insert`, `Is Empty`, `Ceiling`, `Wait`; math, string and
  format functions come from the formula registry
  (`lookup_formula_function`). Session statements: `Sample Data()`,
  `Open( path )` (import-settings replay deferred).
- **Platform dispatch.** One deparser per command head walks the raw
  (unevaluated) argument tree and rebuilds `RoleSpec` / options for
  `run_platform`. Every token constant is built through `normalize_name`
  from the reference spelling (hand-typed symbols had drifted —
  `Kendall's Tau`, `Hotelling's T Square Test`). `Partition`'s
  `Initial Splits` tree is recomputed by the split search (parity proves
  determinism). K Means replay is shape-checked only: the kernel draws a
  fresh RNG and the script carries no seed (deferred emitter gap). DOE
  rebuilds `options[:factors] / :responses / :terms` plus builder
  parameters from the `{ … }` block; the Model script (no `Run`) is
  rejected as a launch command with an explanatory error.
- **Errors** are `ArgumentError`s with the offending token or position;
  unparsed constructs point at the deparser gap by name.

### API

- `parse_script(text) -> Expr` — statement tree (`Expr(:block, …)` for
  several statements).
- `run_script(text; env = ScriptEnv(), table = nothing) -> Vector{Any}` —
  executes and returns one value per top-level statement; a platform
  command's value is its `AnalysisReport`.
- `ScriptEnv(; rng = default_rng(), out = stdout)` — globals, current data
  table, RNG, output stream (`Show` / `Print`).

### Tests

`packages/JDoEScript/test/runtests.jl`, 141 assertions: parser forms
(assignments, `<<` and `<<message` arguments, increment, trailing commas,
blocks over newlines); interpreter (arithmetic, strings, lists, matrices,
indexing, closures with recursion and `Return`, `Expr`/`Eval`/`Eval List`,
`Choose`, `Show` capture, missing propagation, `If`/`For`/`While`);
distribution functions against Distributions.jl; table messages including
`Formula( … )` source spans and `Select Where`; platform replay parity —
29 call shapes across all 21 platform command heads compare
`render_text` trees of the direct run and the replayed script; DOE replay —
full factorial (center points, replicates, seed), screening, custom,
definitive screening, mixture, space filling, Evaluate Design, and the
model-script guard. `JDoEData` (484) and `JDoEPlatforms` (409) confirm the
formula lexer and the emitters are unchanged.

### P6 additions (2026-11-03)

The document layer exercises a few lexical / syntactic forms P5 had not met;
all of them are additive (`JDoEData` 484 and this suite stay green, formula
mode unchanged):

- `\[ ... ]\` literal strings (`JSL( "\[ ... ]\" )` step bodies); the value
  is the body between the delimiters.
- C-style `\"` and `\\` escapes inside strings — the form `script_string`
  has always emitted; previously `\"` ended the string early.
- `::` (`1 :: nvars`, parsed as a `:range` call), `|=` and `|/=`
  (`:appendassign`), and the elementwise family `:+ :- :* :/ :^` (same AST
  heads as `+ - * / ^`).
- Postfix backtick (matrix transpose, `A\``) -> `Expr(:call, :transpose, x)`.
- `:Name( "..." )` — the reference spelling for quoted column references
  such as `:Name( "% Taking (2004)" )` -> `Expr(:col, String)`; `_expr_text`
  re-emits exactly this form.
- Postfix application `f( ... )( ... )` (for example
  `Name( "Means/Anova" )( 1 )`) -> `Expr(:apply, callee, args...)`.


### P8 additions (2026-11-04)

Data-table cell access on the current table, added for the editable grid:
`:Col[i]` reads a cell and `:Col[i] = value;` writes one — `:Name( "Two
Words" )[2] = "w";` for names that are not plain identifiers. The write
converts to the column's element type (`:x[2] = 7` lands as `7.0` in a
numeric column). A column reference anywhere else still raises, exactly as
before: it is only valid inside commands that take columns. Additive — the
formula mode and every P5/P6 statement are unchanged.

## 2. Deferred (also listed in ROADMAP P5)

- GUI constructors (`New Window`, `Dialog`, `Graph Box`, display boxes,
  `<< Set Text` / `<< Reshow`) — the P8 desktop; scripts of the
  `demoNormalDistribution` class run their headless core only.
- String meta-programming (`Substitute`, `Parse`, `Name Expr`, `Arg`,
  `Insert Into`, `Eval` of built strings) and classes (`Define Class`,
  `Method`, hover labels) — the reference Calculators lean on these.
- Table-operation statement replay beyond `New Column` / `Select Where`
  (`Subset`, `Concatenate`, … with the P1-recorded grammar) and `Open` with
  `Import Settings( … )`.
- A seed-carrying script form for K Means replay parity; `<<Fit All` keeps
  ZI/DS variants unrecovered; `Relationship` / `Time Acceleration Baseline`
  / `Add Quantile` are parsed but only exercised at their defaults.
- `:"name"n` script quoting of column names with special characters
  (cross-platform pending item from P3).
