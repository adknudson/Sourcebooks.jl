---
todos:
  - id: write-design
    status: completed
    content: 'Author DESIGN.md covering problem, three layers, core+plugin architecture, typed objects with editor/display behavior, casino reference plugin, pipeline+DAG, transparency/tests, project-as-source, language stance, Present, UX, scenarios, risks'
  - id: write-readme
    status: completed
    content: Add short README.md that states scope (design only) and points to DESIGN.md
  - id: commit-push
    status: completed
    content: Commit and push the design docs on the current branch
name: Slot Math Design
overview: 'Produce a structured design write-up (no code/app) for a domain-agnostic reactive math workbook core, extended by plugins (casino/slots first): Define / Transform / Present, project-as-source, typed objects with attached editors, testable user code, parallel DAG evaluation.'
isProject: false
---
# Slot Math Workbook — Design Write-Up

## Deliverable

A single design document at the repo root: [`DESIGN.md`](DESIGN.md) (plus a short [`README.md`](README.md) pointing to it). **No application, prototype, or runnable code.** The doc is the product of this session.

## Document structure (what will be written)

### 1. Problem framing
- Why Excel wins for reel strips (visual cell edit, ubiquity, sharing)
- Where Excel fails for casino math (fill errors, brittle ranges, named-range tax, layout coupled to calculation)
- Extra Excel failure for **regulated review**: opaque formula webs, hidden named ranges, macros, and “works on my machine” workbooks
- Design goal: keep Excel’s *editability* strengths; remove grid-as-compute; make the math project **reviewable as ordinary source**
- Reframe the product: not “only a slot app,” but a **domain-agnostic workbook kernel** whose first plugin is casino/slots

### 2. Core principle: three layers

```mermaid
flowchart LR
  subgraph define [Define]
    Tables[Tables_Vectors_Dicts_Scalars]
  end
  subgraph transform [Transform]
    Fns[Named_Functions_Pipeline]
    Inter[Intermediate_Objects]
  end
  subgraph present [Present]
    Layouts[Visual_Only_Sheets]
  end
  Tables --> Fns --> Inter --> Layouts
  Inter --> Fns
```

- **Define** — authoritative named objects (typed). Editors come from the type/plugin, not from a universal grid.
- **Transform** — pure, reusable functions/pipelines; domain ops may live in plugins.
- **Present** — layout-only views; uses type display behavior + sheet formatting; never feeds calc.

Hard rule: **presentation never feeds calculation.**

### 3. Domain-agnostic core + extensible visual entry
Major section elaborating the user’s refined model:

```mermaid
flowchart TB
  subgraph core [Core_Kernel]
    EnvPane[Environment_Variable_Pane]
    PrimEditors[BuiltIn_Editors_Table_Vector_Dict_Scalar]
    DAG[Reactive_DAG_Runtime]
    Project[Project_as_Source]
    VisInterface[show_visual_editor_interface]
  end
  subgraph plugin [Casino_or_User_Package]
    Types[Reel_Paytable_etc]
    OptInEditor["show_visual_editor(::Reel)"]
    DomainFns[Domain_Transforms_Properties]
  end
  EnvPane --> PrimEditors
  EnvPane -->|"if method defined"| OptInEditor
  EnvPane -->|"else"| DirectCtor[Construct_in_Code]
  plugin --> VisInterface
```

**Environment / globals pane (core):**
- Every named object is a bound variable visible in an environment pane (REPL/workspace style)
- Creating a table/vector/dict/scalar uses **built-in visual entry**, then binds the result to a name
- That binding is the catalog identity used by transforms and Present

**Extensible visual entry (opt-in interface):**
- Core defines an interface method, e.g. `show_visual_editor(o::T)` (name illustrative; Julia-style multiple dispatch is the inspiration)
- **If a method exists for the object’s type** → UI opens that visual editor and edits the bound value
- **If not** → no special UI required; user constructs/edits the value **directly in code** (normal constructor / literal)
- Built-in primitives already implement the interface (tables, vectors, dicts, scalars)
- Casino types *may* implement it (`Reel` gets a strip column editor); they are never required to

**Why this defuses the earlier “plugin UI framework” tension:**
- Extensibility is a **single optional method**, not a mini IDE SDK or mandatory UI schema
- Same pattern as Julia’s `Base.show`, Tables.jl, etc.: discoverable, progressive, fallback always works
- Domain packages stay mostly data + functions; visual editors are an opt-in convenience layer

**Confirmed separation — editable object vs presentation:**
- Define / environment editing (`show_visual_editor`) is distinct from Present / print display
- Presentation must not imply mutability and must not feed calculation

**Deferred TODO (requirement acknowledged, mechanism later):**
- Visual editor commits must persist: update the bound environment value **and** reflect in either project code or a persistent data file (exact choice — code sync vs data file vs hybrid — left open; figure out in a later design pass)
- Until that mechanism is chosen, the design doc states the invariant only: no editor-only shadow state; headless runs must see the same values

**Other sharp edges (keep as design notes; no new user direction):**
- **Composition**: custom type editor can coexist with generic field editors (e.g. `.symbols` as a vector)
- **Headless**: `show_visual_editor` never on the calc path; missing UI methods cannot change results

Critical transparency rule: visual editors are views over the same values constructors produce.

### 4. Casino reference package (first domain library, not the kernel)
- Concrete types: `Symbol`, `Reel` / `ReelStrip`, `ReelSet`, `Paytable`, `WeightTable`, scenario bundles
- Opt-in: `show_visual_editor(::Reel)` → Excel-like strip column; `Paytable` similarly if desired
- Types without an editor method remain first-class via direct construction
- Domain properties: “no Wild on reel 1”, alphabet closed under strips, etc.
- Domain transforms: window extracts, hit stats, RTP pipelines as library functions in project `src/`
- Proves the extension model: domain value is the package; visual entry is optional sugar on top

### 5. Project-as-source-of-truth (Pluto.jl inspiration)
- Canonical artifact = structured language project (`src/`, `test/`, `docs/`, manifest/lock)
- UI is viewer/editor over that project; plugins contribute types used *inside* the project
- Headless: clone → resolve deps (core + plugins) → run tests/pipeline → same numbers
- Diffable, CI-friendly, regulator-readable

Illustrative layout:

```text
game_math/
  Project.toml / Manifest.toml
  src/
    data/           # Define instances (ctor field serializations)
    transforms/     # user functions + pipeline
  test/
    unit/
    properties/
  layouts/          # Present only
  docs/
```

Plugin packages live as ordinary dependencies (e.g. `CasinoSlots.jl` / `casino_slots`), not magic UI bundles.

### 6. Transparency, discoverability, debugging
- No hidden state; catalog lists every object + defining site + type/plugin
- User code and plugin code are ordinary modules; debuggable with standard tooling
- Provenance across plugin transforms same as user transforms
- Editor actions must translate to explicit source/data edits (auditable diffs)

### 7. Testing model (unit + properties)
- Unit tests for user functions and for plugin-provided functions
- Property checks on typed objects (plugin ships common slot properties; users add game-specific ones)
- Headless test report as QA/regulator artifact

### 8. Transform pipeline + parallel DAG execution
- Reactive DAG over named objects; parallel schedule for independent subgraphs (Dask / Dagger.jl–class)
- Core schedules; plugins only supply node functions and types
- Purity/immutability so parallel recompute stays deterministic

### 9. Language stance (open, Julia-leaning)
- Julia strong fit (Pluto plain-file reactivity, Dagger.jl, multiple dispatch as a natural “attach behavior to Reel” mechanism)
- Python viable if same project + plugin registration contracts hold
- Document **plugin API contract** as the stability surface; host language secondary
- Optional DSL only if it desugars to readable host code

### 10. Presentation layer
- Layout engine in core; **widgets/renderers** registered by type/plugin
- Sheet formatting in Present only; cannot invent new constructor fields
- Export PDF / dead Excel for stakeholders

### 11. UX sketch
- Catalog browser shows objects by type (plugin-provided icons/editors)
- “New Reel” opens that type’s constructor editor
- Pipeline and Layouts unchanged in spirit; both resolve display via type registry
- REPL/tests always available

### 12. Worked scenarios
1. **Slot path:** define alphabet + reels + paytable via casino editors → transforms → Present; property “no Wild on reel 1”; headless review
2. **Extension path (short):** sketch what a second plugin would register (e.g. generic `Matrix` editor or a non-casino type) to show the kernel stays thin

### 13. Comparison matrix
Excel vs monolithic slot app vs **core + casino plugin** on editability, audit, reuse across domains, headless repro, learning curve.

### 14. Risks, non-goals, open questions
- Non-goals: building multiple domain plugins now; game client; lab tool replacement
- Risks: users confusing Present display with Define editors; environment bindings drifting from persistence if writeback is weak
- Open questions / TODOs: **persistence mechanism for visual edits** (code reflection vs data file vs hybrid — deferred); exact `show_visual_editor` signature; field-level generic editing under custom types; domain type versioning; host language choice

## Approach notes
- Elaborate **environment-bound primitives + opt-in `show_visual_editor`** as the extensibility story (not a heavy plugin UI SDK)
- Sharp opinions: three layers; project-as-source; tests; headless parity; editors optional and off the calc path; casino as a domain package
- Softer: final language and DAG library
- No implementation; short pseudocode for the interface + `Reel` method sketch is appropriate

