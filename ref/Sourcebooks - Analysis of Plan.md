# Review & Resource Kit: Slot Math Workbook (Define / Transform / Present)

Below is (1) a critique of the plan with concrete gaps to close, and (2) a curated, verified map of packages/libraries/resources organized by the plan's own sections, plus a start‑to‑finish roadmap. Links are to current docs/repos as of late 2026.

---

## 1. Plan review — what's strong, what's missing

**Strong (keep):**
- Hard rule *"presentation never feeds calculation"* and the three-layer split are the right spine.
- **Project-as-source + headless parity** is the correct answer to the regulated-review problem (diffable, CI-friendly, no hidden state).
- **Opt-in `show_visual_editor` as a single optional method** (Julia-style multiple dispatch) is a much lower-risk extension story than a plugin UI SDK. Precedent: `Base.show`, Tables.jl interfaces, Julia package extensions.
- Casino as *first plugin, not kernel* keeps the core thin.

**Gaps / risks to resolve before or during implementation:**

| # | Gap | Why it matters | Recommendation |
|---|---|---|---|
| 1 | **Persistence mechanism is deferred** but is actually the crux | "No editor-only shadow state" + "headless sees same values" can't be guaranteed without it | Write an ADR now. Three viable strategies (below) with concrete libs |
| 2 | **Mutation semantics** | Julia structs are immutable by default; "editing a bound value" implies mutation, which conflicts with DAG purity/determinism | Prefer **replace-binding** (re-bind the name to a newly constructed value) over in-place mutation; this keeps reactivity functional |
| 3 | **Incremental vs batch reactivity** | Pluto-style *incremental* recompute (cell memoization + topo sort) ≠ Dagger-style *batch* parallel DAG. They solve different problems | Pick Pluto-like scheduler for reactivity; optionally bolt Dagger onto heavy nodes only |
| 4 | **Determinism / RNG** | "Same numbers" claim for regulators requires pinned seeds & recorded RNG state | Pin `MersenneTwister` seeds, record RNG state in a manifest, consider a version-stable RNG wrapper (e.g. `StableRNGs.jl` — verify cross-version stability), and record/replay MC results |
| 5 | **`show_visual_editor` signature** | Needs a crisp contract + guaranteed fallback | Suggest `show_visual_editor(env::Environment, name::Symbol, ::Type{T}) -> T` (returns new value) plus a trait `has_visual_editor(::Type{T})`; never on the calc path |
| 6 | **Plugin API contract surface** | Must be the stability surface, versioned | Use Julia **package extensions** (`[extensions]`/`[weakdeps]` in `Project.toml`) so editor/UI code only loads when UI deps exist; keep kernel dependency-light |
| 7 | **Present vs Define confusion** | Listed as a risk | Enforce via type registry; render Present through separate immutable *view* types so display can't imply mutability |
| 8 | **Excel migration path** | Real strips live in Excel | Add an import step using `XLSX.jl`/`ExcelFiles.jl` (or Python `openpyxl`) to validate the model against real workbooks early |
| 9 | **Domain correctness references** | Needed to make the casino plugin credible | See §9 below (Mead handbook, GLI, NIST, Wizard of Odds, open-source sims) |
| 10 | **Non-goals** | Fine as-is; add "no real-money client", "no regulatory submission tooling yet" | — |

---

## 2. Core kernel & project-as-source (§3, §5)

- **Pluto.jl** — the single most important prior art. Reactive notebook where the `.jl` file *is* the project; state/results embedded in file metadata; cells form a dependency graph. Study its file format and reactivity model.  
  https://github.com/JuliaPluto/Pluto.jl · https://plutojl.org/en/docs/files-open/
- **"Pluto: a reactive Julia notebook with no hidden workspace"** — good write-up of why plain-file reactivity matters for your transparency rule.  
  https://www.opensourceprojects.dev/post/pluto-jl
- **Julia 1.12** (current, Oct 2025) — highlights: redefinable types, new multi-threading, `--trim`. Good baseline to target.  
  https://julialang.org/blog/2025/10/julia-1.12-highlights/
- **Pkg / Project.toml / Manifest.toml** — env + lockfile = your reproducible project record.  
  https://pkgdocs.julialang.org/v1/toml-files/
- **PkgTemplates.jl** — scaffold new core/plugin packages quickly. https://github.com/JuliaCI/PkgTemplates.jl
- **Revise.jl** — live code reloading during dev. https://timholy.github.io/Revise.jl/
- **LanguageServer.jl** — IDE diagnostics on user source (supports "regulator-readable, debuggable code"). https://www.julia-vscode.org/
- **Configurations.jl** / **Preferences.jl** — typed, serializable config/options from TOML; useful for plugin settings & project options.  
  https://github.com/Roger-luo/Configurations.jl · https://github.com/JuliaPackaging/Preferences.jl

## 3. Typed objects: Tables / Vectors / Dicts / Scalars (§3)

- **Tables.jl** — the interface precedent for "typed tabular objects with pluggable backends"; directly inspires your `show_visual_editor` extension model. https://github.com/JuliaData/Tables.jl
- **DataFrames.jl** + **DataFramesMeta.jl** — columnar tables; pandas-like. https://dataframes.juliadata.org/stable/
- **AxisKeys.jl** / **NamedDims.jl** — labeled dimensions (useful for reel × position × symbol arrays).
- **StaticArrays.jl** / **OffsetArrays.jl** — fixed-size & indexed arrays (reel strips, windows).
- **Distributions.jl** — `Categorical`, weighted sampling; core for reel-stop distributions. https://juliastats.org/Distributions.jl/stable/
- **StatsBase.jl** — sampling, histograms, counts. https://juliastats.org/StatsBase.jl/stable/sampling/
- **Combinatorics.jl** — enumerate symbol combinations across reels (paytable math).
- **Random.jl** (`MersenneTwister`) — seedable RNG for reproducible MC.

## 4. Extensible visual entry / opt-in editors (§3)

- **Julia multiple dispatch** — the mechanism. https://zetcode.com/julia/multiple-dispatch/
- **Package extensions** — `[extensions]` + `[weakdeps]` in `Project.toml`; load editor code only when a UI package is present. https://docs.julialang.org/en/v1/manual/code-loading/
- **Observables.jl** — reactive `Ref`s with listeners (Pluto lineage); good for editor↔value binding. https://juliagizmos.github.io/Observables.jl/stable/
- **Rocket.jl** — full RxJS-style reactive library (cold/hot observables, schedulers). https://reactivebayes.github.io/Rocket.jl/
- **Interact.jl** — small web-tech GUIs/widgets in Julia. https://juliagizmos.github.io/Interact.jl/latest/
- **Makie — Observables & Interaction** — event-based interactive viz. https://docs.makie.org/stable/explanations/nodes/index.html
- **InteractiveViz.jl** — interactive visualization built on Makie. https://github.com/org-arl/InteractiveViz.jl
- **Plugins.jl** / **Dispatch.jl** — alternative plugin-registration/dispatch styles if multiple dispatch alone feels too implicit. https://juliapackages.com/p/plugins · https://discourse.julialang.org/t/dispatch-jl/132890
- **Web/desktop UI options** (verify current maintenance): **Blink.jl** (Chromium desktop apps), **Loom.jl**, **Hyperscript.jl** (JS DSL from Julia). For a true Excel-like strip-column editor on the web, consider **AG Grid**, **Handsontable**, or **Glide Data Grid** (canvas-based).

## 5. Persistence of visual edits — the deferred TODO (§3)

Three concrete strategies, each with libraries:

| Strategy | How | Libraries | Trade-off |
|---|---|---|---|
| **A. Code reflection (write-back to source)** | Editor emits/edits constructor calls in `src/data/` | **CSTParser.jl** (CST with spans), **JuliaSyntax.jl** (new parser), **JuliaFormatter.jl** (format output) | Max diffability & "project-as-source"; hardest to implement |
| **B. Data file (side-car)** | Editor writes structured data; constructors read it | **JLSO.jl** (serialized Julia objects), **TOML** (built-in), **JSON3.jl**, **Arrow.jl**, **CSV.jl**, **DuckDB.jl**, **SQLite.jl** | Easy, fast; risks "code vs data" drift |
| **C. Hybrid** | Data file is source of truth; generate/emit code on demand | **Configurations.jl** + **CSTParser.jl** + **JLSO.jl** | Pragmatic; needs a clear precedence rule |

> Precedent: **Pluto** embeds state in the `.jl` file's bottom metadata — i.e., strategy A/C hybrid. For a regulator-facing tool, **A (code write-back)** or **C with explicit precedence** is most defensible. Record the decision as an ADR.

- **CSTParser.jl** — https://www.julia-vscode.org/CSTParser.jl/stable/
- **JLSO.jl** — https://github.com/invenia/JLSO.jl
- **DuckDB.jl** — https://github.com/duckdb/DuckDB.jl

## 6. Transform pipeline + parallel DAG (§8)

- **Dagger.jl** — DAG-based parallel/out-of-core execution across threads, processes, GPUs, multi-machine. Batch-parallel, not incremental-reactive. https://github.com/JuliaParallel/Dagger.jl · https://juliaparallel.org/Dagger.jl/stable/
- **OhMyThreads.jl** — simple task-based multithreading. https://github.com/JuliaFolds2/OhMyThreads.jl
- **FLoops.jl / ThreadsX.jl / Transducers.jl** — higher-level parallel folds. (JuliaFolds2 org)
- **Tasks.jl / Distributed.jl** (Base) — low-level scheduling.
- **GraphPlot.jl** — render the pipeline DAG for the UX sketch (§11).
- **Python alternatives** (if you choose Python host): **Dask**, **Prefect**, **Dagster**, **Apache Airflow**, **NetworkX**. Comparison: https://llms.astronomer.io/airflow-vs-dagster-vs-prefect

> Note the reactivity gap: for *incremental* recompute on edit, model after **Pluto's** cell-level memoization + topological sort; reserve **Dagger** for heavy/simulation nodes.

## 7. Presentation layer (§10)

- **CairoMakie.jl** — vector graphics to SVG/PDF, publication quality (great for reel/paytable diagrams). https://docs.makie.org/stable/explanations/backends/cairomakie.html
- **Cairo.jl** — low-level vector drawing (custom strip/paytable PDFs).
- **VegaLite.jl** — declarative, interactive charts (grammar of interactive graphics). https://www.queryverse.org/VegaLite.jl/stable/
- **Gadfly.jl** (ggplot2-style) / **Plots.jl** (broad, easy) / **AlgebraOfGraphics.jl** (grammar).
- **PrettyTables.jl** — terminal/REPL tables (catalog browser, env pane).
- **Documenter.jl** + **DocumenterTypst.jl** — docs & fast PDF via Typst. https://lucifer1004.github.io/DocumenterTypst.jl/stable/
- **Weave.jl** / **Literate.jl** — literate reports (regulator-readable math write-ups). https://weavejl.mpastell.com/stable/
- **"Dead Excel" export**: **XLSX.jl** (JuliaData; `writetable` accepts any Tables.jl table) https://juliadata.org/XLSX.jl/stable/ · **ExcelFiles.jl** (FileIO; read xlsx/xls, save xlsx) https://github.com/queryverse/ExcelFiles.jl · Python: **openpyxl**, **XlsxWriter**.
- **Typst** / **WeasyPrint** / **ReportLab** — PDF generation options.

## 8. Testing model (§7)

- **TestItemRunner.jl** — standalone `@testitem` blocks, parallel across workers, integrates with `Pkg.test()` & CI. https://github.com/julia-testitems/TestItemRunner.jl · https://julia-testitems.org/
- **Coverage.jl** — test coverage.
- **Property-based testing**: **PropertyCheck.jl** (Julia; https://github.com/cpritcha/PropertyCheck) — note Julia PBT ecosystem is small; **Hypothesis** (Python, mature) https://hypothesis.readthedocs.io/ ; **fast-check** (JS/TS) for reference.
- **Static analysis**: **JET.jl** (https://aviatesk.github.io/JET.jl/) and **Aqua.jl** (https://github.com/JuliaTesting/Aqua.jl) — catch type/ambiguity bugs before runtime; great for a "QA/regulator artifact".
- **Python data validation** (if Python host): **pydantic**, **Pandera**, **Great Expectations**.

## 9. Casino / slots domain reference (§4)

**Books & papers**
- **Daniel R. Mead, *Handbook of Slot Machine Reel Strips*** (1983) — 200+ computer-generated charts + a chapter on formulating payout-statistics equations. https://www.slotmachinebooks.com/product-page/handbook-of-slot-machine-reel-strips
- ***The Mathematics of Slots: Configurations, Combinations, Probabilities*** (slotdesigner.com / Academia.edu) — symbol distribution, line configs, win probabilities, RTP. https://www.academia.edu/6993561/ · http://slotdesigner.com/wp/wp-content/uploads/Elements-of-Slot-Design-3rd-Edition.pdf
- **Wizard of Odds — "How to Calculate the Return for a Slot Machine"** — worked weight/paytable → expected return. https://wizardofodds.com/games/slots/appendix/2/
- **runtheslots.com — "Slot Machine Math"** — RNG, RTP, hit frequency, volatility, worked example. https://runtheslots.com/learn/slot-machine-math
- **chipy.com — "The Maths Behind Slots Odds"** (mathematician's perspective). https://chipy.com/academy/slots/slots-odds

**Open-source code (cross-check & inspiration)**
- **slot-math-toolkit** (SourceForge, Python) — RTP via MC, bonus-buy ROI, variance scoring. https://sourceforge.net/projects/slot-math-toolkit/
- **ingwatson/casino** (GitHub, Python) — theoretical RTP + large-scale sim. https://github.com/ingwatson/casino
- **kenfuciousd/Math_Simulator** (GitHub) — *reads Excel .xlsx* and builds a virtual 3/5-reel machine → directly validates your Excel-import story. https://github.com/kenfuciousd/Math_Simulator
- **SteveKo837/slot-reel-generator** (GitHub) — physical vs logical reel-stop modeling. https://github.com/SteveKo837/slot-reel-generator
- **slotmath.org** — open research datasets & verification tooling. https://slotmath.org/en/research/

**Standards / regulated review**
- **GLI-11 v2.1 (Gaming Devices)** PDF — https://gaminglabs.com/wp-content/uploads/2018/09/GLI-11-v2-1.pdf · **GLI standards index** — https://gaminglabs.com/gli-standards/ · **GLI-19** (interactive) also relevant.
- **NIST SP 800-22 Rev.1a** (RNG statistical test suite) — https://nvlpubs.nist.gov/nistpubs/legacy/sp/nistspecialpublication800-22r1a.pdf · pair with **SP 800-90B** entropy assessment.
- Test labs for context: **eCOGRA**, **iTech Labs**, **BMM Testlabs**, **SQS**.

## 10. Prior art & research (problem framing §1)

- **"A Formal Semantics for the Spreadsheet Core"** (TrendsFP 2025) — formal model of spreadsheet computation; useful for your "grid-as-compute" critique. https://trendsfp.github.io/2025/abstracts/paper-005.pdf
- **"The Semantic Spreadsheet"** (Univ. of Bath / IEEE) — semantically accurate spreadsheet data model. https://researchportal.bath.ac.uk/en/publications/the-semantic-spreadsheet/
- **Spreadsheet risk in audit** (failure modes: broken ranges, silent overwrites, hidden rows, version drift). https://www.lekhya.in/resources/spreadsheet-risk-in-audit-work
- **Excel formula auditing & named-range best practices** (what your tool replaces/augments). https://www.journalofaccountancy.com/issues/2026/dec/using-excels-formula-auditing-tools-to-find-hidden-spreadsheet-errors/ · https://formulaudit.com/blog/excel-named-ranges-best-practices/

---

## 11. Recommended concrete stack (if you want a default)

- **Language:** Julia 1.12+ (multiple dispatch + Pluto/Dagger/Tables precedent). Keep Python as a documented fallback with `pluggy` (https://pluggy.readthedocs.io/) + entry points for the plugin contract.
- **Project model:** Pluto-inspired plain `.jl` files + `Project.toml`/`Manifest.toml`.
- **Tables:** `Tables.jl` interface + `DataFrames.jl` backend; `Distributions.jl`/`StatsBase.jl` for sampling.
- **DAG:** Pluto-style incremental scheduler for reactivity; `Dagger.jl` (or `OhMyThreads.jl`) for heavy simulation nodes.
- **Editors:** opt-in `show_visual_editor` via multiple dispatch + package extensions; built-ins for table/vector/dict/scalar; persistence via **strategy A or C** (CSTParser/JuliaSyntax write-back, with JLSO/TOML as side-car).
- **Present:** `CairoMakie.jl`/`VegaLite.jl` + `PrettyTables.jl`; export via `DocumenterTypst.jl`/`Weave.jl` (PDF) and `XLSX.jl` (Excel).
- **Testing:** `TestItemRunner.jl` + `PropertyCheck.jl`/`Hypothesis` + `JET.jl`/`Aqua.jl` + `Coverage.jl`; headless report artifact.
- **Plugin contract:** versioned API (types, transforms, properties, optional editors, display); `Preferences.jl` for settings.

## 12. Start-to-finish roadmap

| Phase | Deliverable | Key resources |
|---|---|---|
| 0 | **ADRs**: language, persistence strategy, DAG model, mutation semantics | §5, §6, §10 research |
| 1 | Kernel skeleton: typed objects, environment pane, project-as-source | Pluto.jl, Tables.jl, Pkg, Configurations.jl |
| 2 | Transform pipeline + DAG scheduler (pure funcs) | Dagger.jl / OhMyThreads.jl, Pluto reactivity model |
| 3 | Present layer: layouts, renderers, PDF/Excel export | CairoMakie, VegaLite, DocumenterTypst, XLSX.jl |
| 4 | Visual-editor mechanism + persistence | CSTParser/JuliaSyntax, JLSO/TOML, package extensions, Interact/Makie |
| 5 | Casino plugin: Reel/Paytable/WeightTable + editors + properties + MC sim | Distributions/StatsBase/Combinatorics, Mead handbook, slot-math-toolkit, Math_Simulator |
| 6 | Testing + headless parity + regulator artifacts | TestItemRunner, PropertyCheck/Hypothesis, JET/Aqua, GLI-11, NIST SP 800-22 |
| 7 | Worked scenarios, comparison matrix, docs | §12 of plan, §10 prior art |

---

**Bottom line:** the plan's architecture is sound; the two things to nail down *now* (rather than "later") are **(a) the persistence/write-back mechanism** and **(b) the incremental-vs-batch reactivity + determinism model**. Everything else above drops cleanly into the existing Define/Transform/Present structure. If you'd like, I can draft the ADR for the persistence decision or sketch the `show_visual_editor` trait/signature in pseudocode next.