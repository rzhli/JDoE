# Document layer (P6) — `JDoEDoc`: journals, projects, workflows, notebooks, apps, add-ins

The reference ships five document families beside data tables: journals
(`.jrn`), projects (`.jmpprj`), workflows (`.jmpflow`), notebooks
(`.jmpnb`), report windows (`.jrp`), plus the packaging formats for
add-ins (`.jmpaddin`) and the Application Builder (`.jmpappsource` /
`.jmpapp`). The vault holds every interesting one **as plain
script-dialect text** except the add-in (a ZIP), so the P5 parser does the
reading. `JDoEDoc` gives each family a model, a reader, a writer and tests
that round-trip the reference samples. Where the installed tree is silent
the choice is marked *Inferred*.

## 1. Evidence (Observed, from the vault samples)

- **Journal** (`Samples/STIPS/White_Polymer.jrn`, UTF-8 BOM, header
  `/* JMP 14.2.0   01 */`, ~628k chars): a serialized display tree whose
  segments are separated by U+2028; the separator doubles as an *omitted
  comma* (it may stand for `,`, or for nothing after an opening bracket),
  and the document contains several top-level box roots, not one. Box
  census: `TextEditBox(116)`, `tFrameBox(107)`, `ListBox(74)`,
  `OutlineBox(38)` (`open(0), title("..."), closeOrient(1), sub( ... )`),
  `ButtonBox(20)`, `ScaleBox(14)`, `PictureBox(11)`, `BorderBox`,
  `ParallelScaleBox`, `OwnerBox`. Pictures are
  `PictureBox(sub(PictBox(picture(size(460,90), png(47907, "chunk",
  "chunk", ...)))))`: the base64 is cut into ~250-char string chunks
  (comma + U+2028 between them), `47907` is the **decompressed** size, and
  the decoded payload is a **zlib stream of the PNG**. Inside strings
  U+2028 becomes a line break; `\"` / `\\` / `\!x` escapes occur.
- **Project** (`Samples/Projects/*.jmpprj`, 8 text samples, CRLF, header
  `/* JMP x */`): `New Project( Run Script( Open( "$SAMPLE_DATA/…",
  Set Window ID( "a9d8…" ) ); … ), Set Layout( H Splitter Box(
  <<Set Sizes( {0.48, 0.52} ), V Splitter Box( … Tab Page Box( Title( "…" ),
  Window ID( "…" ) ) … ) ) ) )`. Tables are referenced by path (not
  embedded). `Dinosauriformes.jmpprj` is the one **ZIP-packed** project
  (PK magic): the document text lives in its `project.jsl` entry
  (`new Project( … )`, `$PROJECT/...` paths, `jmpprj://untitled/...`
  window ids), beside `format.jsl` and a `contents/` folder.
- **Workflow** (`Samples/Workflows/*.jmpflow`, 3 samples):
  `Workflow( Names Default To Here( 1 ), Show_Action_History( 0 ),
  Run_On_Open( 0 ), Allow_Data_Prompting( 1 ), References( Ref_Table(
  Ref_Table_Name( … ), Ref_Mode( "If Necessary" ), Ref_Columns(
  Ref_Column( Ref_Column_Name( … ), Ref_Mode( … ) ) ) ) ), Assets( Asset(
  Asset_Name( "$TEMP/…" ), Asset_FileName( … ), Asset_Data( <base64> ) ) ),
  Export_Configs( Config( Paths, Presentation_Mode( 0 ) ) ), Steps(
  Workflow_Step( Type( "JSL" ), Display_Name( … ), Notes( … ),
  ID( … ) / Time_Updated( … ) or Time_Added( … ), JSL( "\[ … ]\" ),
  Event_Handlers ), Workflow_Group( Workflow_Step( Type( "ForEach" ),
  Source_ID( … ), … ), … ) ) )`. Step bodies use the `\[ … ]\` literal
  string form (with embedded quotes and newlines).
- **App** (`Samples/Apps/*.jmpappsource`, 12 samples; `Samples/Dashboards/`
  are the same grammar, 2 more): `JMP App( Set Name( … ), Set Description( … ),
  Auto Launch( 1 ), … , Parameters` (bare, or `( { "yVar", "Y", 1, 99,
  "Numeric", "Continuous" } )`), `Tables( DataTable1 = GuiTable( Set Path(
  "$SAMPLE_DATA/…" ), Set Label( … ), Set Location( "Current Data Table" ),
  Set Invisible( 0 ) ) ), Thumbnail( New Image( Char To Blob( "<base64>",
  "base64compressed" ) ) ), <module tree: `Name = Outline Box( … )`
  assignments with `<<` setters, `Initialize( … )` blocks, `Script( "\[ … ]\" )`,
  `Allocate( … )`>`). Quirks observed: the assignment inside `Tables(...)`
  parses as a call; `Char To Blob` takes two arguments and the base64 data
  is prefixed by **one flag character** (length ≡ 1 mod 4); the module
  scripts use JSL elementwise operators (`r :* Cosine( t )`), postfix
  transpose (`adj\``), `:Name( "…" )` quoted columns and postfix
  application (`Name( "Means/Anova" )(1)`).
- **Add-In** (`Samples/Scripts/Simple Calculator.jmpaddin`): a ZIP with
  `addin.def` (`id="com.jmp.sample.calculator"` / `name="Simple Calculator"`),
  `addin.jmpcust` (XML `jm:menu_and_toolbar_customizations` inserting a
  command into the `ADD-INS` menu, `jm:action type="path"`
  `$ADDIN_HOME(com.jmp.sample.calculator)\calculator.jsl`, an icon path),
  the script and the icon. The string table documents the lifecycle
  ("no addin.def file was found in the root of the .jmpaddin file", ID
  ≤ 100 chars, install / uninstall / version checks).
- **Notebook** (no `.jmpnb` sample in the vault): the xstr vocabulary shows
  a block-sequence document: New Notebook, Capture to Notebook, blocks with
  an embedded log, run-all, section numbers, reorder, "Loads the provided
  `.ipynb` file as blocks", "Exports the notebook to a JSL script" /
  "to a Python script", export blocks to a workflow.
- **Report** (`.jrp`): no sample and no dedicated vocabulary found — per the
  reference-only scope the format is dropped rather than invented.

## 2. Decisions (Inferred where the tree is silent)

- **Package `JDoEDoc`** depends on `JDoECore` / `JDoEData` / `JDoEScript`
  plus **`CodecZlib` and `ZipArchives`**, chosen from presented options on
  2026-11-03 (both were already in the dependency graph, so adopting them
  needed no downloads). `CodecZlib` decodes the journals' zlib picture
  streams; `ZipArchives` reads/writes add-in packages and the zip-packed
  project. `Base` in Julia 1.13 exposes no libdeflate / zlib entry points,
  which is why a library is needed at all.
- **File extensions are JDoE-branded** (no JMP extensions are written):
  `.jdoejrn`, `.jdoeprj`, `.jdoeflow`, `.jdoenb`, `.jdoeapp`, `.jdoeaddin`.
  The *grammar* mirrors the observed text dialects, with our header comment
  (`// JDoE journal` style) replacing the reference version header.
- **Journal model**: `Journal` = ordered items; each item is a `ReportNode`
  (any platform report's root), a `TextNode`, a `PictureNode` (decoded PNG
  bytes) or an `OpaqueNode` (re-parseable source text of a box outside the
  modeled subset); `append!` accepts reports, nodes and strings. Reading
  normalizes U+2028 (comma insertion / statement breaks, with in-string
  conversion to newlines), accepts several top-level roots and any mix of
  glued `)sub(` siblings. Writing re-compresses pictures with
  `CodecZlib.ZlibCompressor` and emits `png( <decompressed size>,
  "<base64>" )`; `OpaqueNode`/`PictureNode` `show` methods truncate so
  diagnostics stay short.
- **Project model**: `Project` = named tables (path + window id) plus a
  layout tree (`SplitterBox` / `TabBox` / `TabPageBox` / `OpaqueLayout`);
  statements inside `Run Script` other than `Open` are kept verbatim in
  `extra_script`, and unknown top-level arguments (`Set Bookmarks( … )`,
  `Size( … )` …) in `extra_project`. `load_project` reads the `project.jsl`
  entry of zip-packed containers.
- **Workflow model**: `Workflow` = four flags + `references` +
  `assets` (decoded bytes) + `steps` + `extra` (e.g. `Export_Configs`);
  `WorkflowStep` carries type / display name / notes / id / source id /
  time key + value / script / extra / children (a `"Group"` step with
  children represents `Workflow_Group`). Writing emits `\[ … ]\` literals
  for step bodies. `run_workflow` executes the `"JSL"` steps through one
  shared `ScriptEnv`; group children run once and assets are not
  materialized (*Inferred*: the reference's ForEach semantics belong to the
  P8 desktop).
- **Add-In model**: `AddIn` = `id` / `name` / `files` (every non-directory
  entry name → bytes, verbatim). `save_addin` regenerates `addin.def` from
  the fields and stores the rest unchanged; `addin_commands` returns
  `(name, caption, action)` triples with a regex view over
  `addin.jmpcust` (*Inferred*; installing menus and resolving
  `$ADDIN_HOME` is P8).
- **App model**: `AppSource` = name / description / header `settings`
  (re-parseable text) / `Parameters` text / `tables` (`AppTable` with
  pretty `Set …` props) / `thumbnail` bytes / `body` (the module tree as
  re-parseable opaque text). The thumbnail takes only the first
  `Char To Blob` argument, filters to the base64 alphabet and drops the
  reference's one-flag-character prefix when the length says so
  (`length % 4 == 1`); the `"base64compressed"` marker is read but not
  re-emitted. Execution is P8.
- **Notebook model** (*Inferred*, no sample): `Notebook` = title + ordered
  `NotebookBlock`s (`:script` / `:text` / `:report`) with a rendered
  `output` snapshot; the format is our text grammar
  `Notebook( "title", Block( kind, "source", "output" ), … )`.
  `run_all!` evaluates `:script` blocks through `run_script` in one shared
  environment; `notebook_script` joins the script blocks.
- **Script-layer additions** (shared lexer / parser; all additive, formula
  mode unchanged): `\[ … ]\` literal strings, C-style `\"` / `\\` inside
  strings, `::` / `|=` / `|/=` / elementwise `:+ :- :* :/ :^`, postfix
  backtick transpose, `:Name( "…" )` quoted columns, postfix application
  `f( … )( … )` (see `docs/specs/Script.md` §1 "P6 additions").

## 3. API (exports)

- Journals: `Journal`, `PictureNode`, `OpaqueNode`, `journal_text`,
  `journal_from_text`, `save_journal`, `load_journal`.
- Projects: `Project`, `ProjectTable`, `ProjectLayout`, `SplitterBox`,
  `TabBox`, `TabPageBox`, `OpaqueLayout`, `add_table!`, `project_script`,
  `project_from_text`, `save_project`, `load_project`.
- Workflows: `Workflow`, `WorkflowStep`, `WorkflowAsset`,
  `WorkflowRefTable`, `WorkflowRefColumn`, `workflow_text`,
  `workflow_from_text`, `save_workflow`, `load_workflow`, `run_workflow`,
  `workflow_steps`.
- Add-ins: `AddIn`, `load_addin`, `save_addin`, `addin_definition`,
  `addin_commands`.
- Apps: `AppSource`, `AppTable`, `app_text`, `app_from_text`, `save_app`,
  `load_app`.
- Notebooks: `Notebook`, `NotebookBlock`, `add_block!`, `run_all!`,
  `notebook_script`, `notebook_text`, `notebook_from_text`,
  `save_notebook`, `load_notebook`.

## 4. Tests

`packages/JDoEDoc/test/runtests.jl`, 235 assertions. Journal: synthetic
append of a live report + table + picture with save/load, plus the
reference `White_Polymer.jrn` (item count, the picture decodes to a
47907-byte PNG with signature and IEND, opaque preservation, count-equal
round trip). Project: synthetic model round trip and all reference samples
including the zip-packed one (tables / layout / extra script equality).
Workflow: all three samples (every JSL body parses, structural round trip
including references and assets) plus a synthetic two-step run through a
shared `ScriptEnv`. Add-in: the `Simple Calculator.jmpaddin` (id / name,
4 entries, menu-command view) and a save/load round trip. App: all 14
samples (fields equal, full text idempotent). Notebook: a run-all /
export / save-load cycle. `JDoEData` (484), `JDoEScript` (141) and
`JDoEPlatforms` (409) confirm the script-layer additions are additive.

## 5. Deferred (also in ROADMAP P6)

- Add-In install/uninstall lifecycle, menu registration and
  `$ADDIN_HOME` resolution (P8 desktop).
- Application execution (windows, modules, data binding; P8); the P6 model
  is parse/emit plus field access.
- Workflow loop semantics beyond "group children run once" and asset
  materialization for new files (the samples' assets round-trip).
- `.ipynb` load and Python export (P7 connectors); `.jrp` (no sample — the
  format is dropped per the reference-only scope).
- Exact byte-level journal fidelity beyond the observed box subset (unknown
  boxes are preserved as opaque, re-parseable text).
