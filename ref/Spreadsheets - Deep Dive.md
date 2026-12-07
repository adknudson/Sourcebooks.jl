# Deep Research Dump — §9 (Casino/Slots Domain) & §10 (Prior Art)

**Status note:** the deep-research run failed (`Local model never started producing output`), so this is a consolidation of (a) what the earlier searches actually returned this session and (b) my own background knowledge. I've tagged every item so you can triage what to verify:

- ✅ **Verified this session** — a search result pointed at it
- ⚠️ **From background knowledge** — plausible/likely real, **must verify** before citing in DESIGN.md
- ❓ **Uncertain / possibly mis-remembered** — treat as a lead, not a fact

Nothing here should go into the design doc as a citation until it's ✅'d.

---

## §9 — Casino / Slots Domain Reference

### 9.1 The domain math you'll need the plugin to express

**Core objects (maps to your `Symbol`, `Reel`, `ReelSet`, `Paytable`, `WeightTable`):**

| Concept | What it is | Why it matters to the design |
|---|---|---|
| Physical strip | Sequence of stops on a real/visual reel | Display-only; **must not** feed calc (your hard rule) |
| Virtual strip / stop table | Weighted array mapping RNG output → physical stop | This *is* the authoritative object; length ≫ physical |
| Reel positions / window | Visible rows per spin (e.g. 3-4-5) | Window extraction = pure function on strip |
| Weight table | Symbol → stop count → probability | Derived object; must be *computed*, not hand-entered |
| Paytable | Symbol combo → payout, often bet-scaled | Function of bet; bet-dependent RTP is a real edge case |
| RNG → stop mapping | Uniform integer mod strip length (or lookup) | Determinism + seed = your headless-parity story |

**Metrics the plugin should expose as pure functions:**

- **RTP** = Σⱼ pⱼ·payⱼ / bet, where for independent reels p(combo) = Πᵣ (count(sym, reel r) / len(reel r))
- **Hit frequency** = P(any win); binomial SE = √(p(1−p)/N)
- **Variance/σ** = E[X²] − E[X]² in bet units
- **Theoretical hold** = 1 − RTP; **coin-in/out**, **GGR**, **expected loss/hour** (needs spin duration + session length — extra objects)
- **Volatility index** — several competing definitions; pick one and document it (⚠️ no single industry standard)

**The single most useful quantitative insight for your doc — why MC alone can't certify math:**

SE of estimated RTP ≈ σ/√N. To pin RTP to ±0.5% at 95% confidence with σ ≈ 10 bet-units:

> N ≥ (1.96·10 / 0.005)² ≈ **15.4 million spins**

That's the argument for **closed-form enumeration** as the primary path with MC as *cross-check only* — and it justifies your "property tests + deterministic pipeline" stance. High-volatility games push this to 10⁸–10⁹ spins.

**Combininatorial blowup / when closed form fails:**
- Full enumeration = Πₗ Lᵣ stop-combinations → explodes with strip length
- Independent reels → marginalize per reel (cheap)
- Cascades/avalanches, hold-and-spin, cluster pays → need **Markov/state-space or recursion**, not closed form
- Megaways-style dynamic row counts → enumerate per-reel position counts
- **Bonus buy / ante bet / progressive** → RTP becomes bet- and purchase-dependent; model as separate weighted outcomes
- **Skill-stop (hold & spin)** → player stop timing is itself a random variable in the model

### 9.2 Domain properties worth encoding as property tests (§4 of your plan)

From your plan + standard practice (⚠️ the specific property list is my synthesis, not a cited source):

1. Alphabet closed under all strips; no undefined symbols
2. "No Wild on reel 1" (your example) — generalizes to any symbol-restriction table
3. Strip length ≥ number of logical stops; weights non-negative
4. Σ weight per reel = strip length (invariant under editing)
5. Paytable covers all declared combinations; payouts > 0
6. RTP within configured tolerance band (e.g. 88–96%)
7. Max-win cap / exposure per spin bounded
8. Scatter payout independent of payline wins (if designed so)
9. Feature-trigger probability matches declared hit frequency
10. **Round-trip invariant:** editor → persisted value → constructor → same object (this is your *persistence ADR test*)

### 9.3 Reference literature

| Resource | Verified? | What it gives you |
|---|---|---|
| **Mead, *Handbook of Slot Machine Reel Strips* (1983)** — slotmachinebooks.com / openlibrary / WorldCat | ✅ | 200+ computer-generated charts of factory-standard strips; **a full chapter on formulating payout-statistics equations**. Closest thing to a canonical math reference. Physical book, 1983 — dated notation, but the math is timeless |
| ***The Mathematics of Slots: Configurations, Combinations, Probabilities*** — slotdesigner.com (2nd/3rd ed. PDFs) + Academia.edu | ✅ | Symbol distribution on reels, line configs, win-event probabilities, RTP scaling worked examples. Free PDFs. Author's "Elements of Slot Design" series |
| **Wizard of Odds — "How to Calculate the Return for a Slot Machine"** (wizardofodds.com/games/slots/appendix/2/) | ✅ | Worked example: weight tables + paytable → expected return. Best free sanity-check of your closed-form code |
| **Wizard of Odds — Slot Machine Basics** (/games/slots/basics/) | ✅ | Explicitly notes slots odds aren't externally quantifiable — good quote for your "opaque formula web" framing |
| **runtheslots.com/learn/slot-machine-math** | ✅ (page) ⚠️ (site authority unknown) | RNG, RTP, hit frequency, volatility, EV with worked example. Modern tutorial quality; verify before citing |
| **chipy.com/academy/slots/slots-odds** | ✅ (page) ⚠️ (commercial/affiliate site) | House edge = inverse of EV; mathematician's framing. Use as cross-check, not authority |
| **slotmath.org/en/research/** | ✅ | Claims reproducible empirical studies, 100M-spin MC datasets, open verification tooling. **Worth investigating — potentially directly useful datasets for validating your simulator.** ⚠️ Quality/legitimacy unverified |
| **NIST SP 800-22 Rev.1a** (PDF on nvlpubs.nist.gov) | ✅ | RNG statistical test suite. Note: it's a *methodology*, not a certification |
| **SP 800-90A/90B** (entropy assessment) | ✅ (referenced) | Companion to 800-22 for entropy sources |
| **GLI-11 v2.1 (Gaming Devices)** — gaminglabs.com PDF; GLI standards index | ✅ | The regulated-review standard your whole "reviewable as source" pitch targets. v3.0 exists per gamingcompliance.io (✅ page, ⚠️ details) |
| **GLI-19** (interactive/online) | ✅ (named) | The online equivalent; you'd want both if targeting iGaming |
| **Kirk Smith, *Win at Slots*** | ⚠️ | Frequently cited slot-math book; I can't confirm edition/contents |
| **Chris Crockford slot-math writings** | ❓ | I associate this name with slot math articles; cannot confirm title/venue |
| **Near-miss / structural-characteristics research** (Clark et al.; Gainsbury; Auer & Griffiths; Weatherly et al.) | ⚠️ | Gambling-research literature on near-misses as "losses disguised as wins" and structural machine characteristics. **Relevant if you want your doc to engage with why virtual-strip weighting is ethically/regulatorily sensitive** — near-miss design is literally a strip-weighting choice |
| **UK Gambling Commission Remote Gambling & Software Technical Standards (RTS)** | ⚠️ | Non-GLI regulatory path; RTS numbers I can't confirm |
| **Nevada GCB / NAC 585 technical requirements** | ⚠️ | Jurisdiction-specific; flag as out-of-scope unless you name a target market |
| **Test labs: eCOGRA, iTech Labs, BMM Testlabs, SQS** | ✅ (named) | Who actually performs type-testing; useful for the "regulator-readable artifact" framing |

**Additional RNG/statistical test tooling to evaluate (⚠️ all from background knowledge):**
`Dieharder`, `TestU01` (Small Crush/Big Crush), `PractRand`, `ent`, `auctest`, plus JS `stats`/`jstat`. Also Kolmogorov–Smirnov and χ² for comparing simulated outcome distributions against closed-form — that's your MC-vs-analytic cross-check harness.

### 9.4 Open-source code (cross-check targets)

| Repo | Verified | Value |
|---|---|---|
| **kenfuciousd/Math_Simulator** | ✅ | **Reads Excel .xlsx directly** and builds a 3/5-reel virtual machine. *The* best early validation target for your Excel-import story — real-world .xlsx formatting conventions |
| **slot-math-toolkit** (SourceForge) | ✅ | Python: MC RTP verification, **bonus-buy ROI**, variance scoring (1–5), session sim. Closest existing thing to your plugin's function set |
| **ingwatson/casino** | ✅ | Python: theoretical RTP + large-scale sim. Good analytic-vs-sim comparison reference |
| **SteveKo837/slot-reel-generator** | ✅ | Explicitly documents the **physical stop vs logical reel stop ambiguity** — a real modeling decision your `Reel` type must resolve |
| **Bh4pomet gist (5-reel slot)** | ✅ | Small emulated machine; useful for window/stop mechanics |
| **markjamesm gist (functional slot in Python)** | ✅ | Recursive/functional formulation — stylistically relevant to your pure-function transform stance |
| itsCodingCasper/Slot-Machine | ✅ | Monte Carlo study of payout rules → RTP |
| slotmath.org tooling | ✅ (site) ⚠️ | See above |

**Reading order for §9:** Mead's payout-statistics chapter → Wizard of Odds worked example → your closed-form implementation → slot-math-toolkit / Math_Simulator cross-check → MC harness → GLI-11 for the review-artifact shape.

---

## §10 — Prior Art & Research (Problem Framing)

### 10.1 Spreadsheet semantics & the "grid as compute" critique

| Resource | Verified | Relevance |
|---|---|---|
| **"A Formal Semantics for the Spreadsheet Core"** (TrendsFP 2025, PDF) | ✅ | Formal model of spreadsheet computation via an extension of Strachey's model. **Direct ammunition for your §1 critique** — lets you say the failure is structural, not user error |
| **"The Semantic Spreadsheet"** (Univ. of Bath / IEEE ICECCS 2020) | ✅ | Proposes a semantically accurate spreadsheet data model — i.e., someone already concluded "cells ≠ meaning." Near-neighbor to your Define/Present split |
| **Spreadsheet risk in audit work** (lekhya.in) | ✅ | Names the failure modes: broken formula ranges, silent overwrites, hidden rows, **version drift**. Maps ~1:1 onto your plan's §1 bullets |
| **JoF — "Using Excel's Formula Auditing tools to find hidden errors"** (Dec 2026) | ✅ | Shows the *incumbent remedy* is reactive auditing, not prevention — good contrast for your design goal |
| **formulaudit.com — named-range best practices** | ✅ | Documents the "named-range tax" you cite (scope, growing ranges, imported names, hidden/unused names) |
| **OpenStax — "Auditing Formulas and Fixing Errors"** | ✅ | Baseline textbook framing of the status quo |
| **Panko & Halverson spreadsheet-error studies** | ⚠️ | The canonical empirical work: high error rates in organizational spreadsheets, error taxonomy. **Strongest available empirical citation for §1** — I recall figures in the high-80s% of spreadsheets containing at least one error, but **do not cite the number without verifying** |
| **Powell, Baker & Lawson — spreadsheet audit / critical success factors** | ⚠️ | Complementary audit literature |
| **Excel/Sheets Turing-completeness notes** | ❓ | I believe there are write-ups arguing IF+iterative-calc makes it Turing-complete; can't confirm a citable source |

### 10.2 Incremental / reactive computation (your DAG + reactivity model)

This is the body of CS literature your §8 and persistence decisions should sit inside. All ⚠️ unless noted:

- **Functional Reactive Programming** — Conal Elliott (2003). Origins of "values that recompute on change."
- **Salsa** (Rust, used by rust-analyzer) — **incremental computation framework with memoized, dependency-tracked queries.** This is architecturally the closest existing thing to what your reactive kernel needs, and it's proven in a real editor/tooling context. **Highest-value read in this subsection.**
- **Adapton** — Compton et al., self-adjusting computation with incremental memoization.
- **"Web IDEs / web compilers"** — dependency-graph-driven editing; relevant to editor↔source write-back.
- **Memoir / spreadsheet performance work** (Shinnar, Neumagher et al.) — ⚠️ I'm confident there's academic work on **parallelization and inefficiency detection in multi-user spreadsheets**; exact titles unverified. Directly relevant: someone has already studied why spreadsheet recompute is wasteful.
- **Dataink** (Microsoft Research) — ⚠️ hybrid spreadsheet + data-science threads programming. A near-neighbor: spreadsheet UI over real compute.
- **Barista** (Microsoft Research) — ⚠️ spreadsheet-based data science; same lineage.
- **Google Dataflow / MillWheel / Naiad** (Murray et al., SOSP 2013; "The Dataflow Model") — the canonical dataflow-model papers behind batch/incremental DAG execution.
- **Pluto.jl docs + "Pluto: a reactive Julia notebook with no hidden workspace"** — ✅ the one *verified* anchor: plain-file reactivity, cells as dependency graph, state embedded in file. Your §5 already cites it; it's also your best prior art for **persistence strategy A**.

**Key architectural distinction to nail in an ADR:** Pluto-style **incremental** recompute (cell memoization + topological sort) vs Dagger-style **batch parallel** DAG. They are not the same tool and your plan currently conflates them.

### 10.3 Project-as-source / reproducible-artifact prior art

⚠️ all, by topic (these are well-known, low citation risk, but verify version specifics):

- **Workflow-as-DAG-as-source:** `Snakemake`, `dbt`, `Luigi` (Spotify), `Nextflow`, `Make`, `Dagster`/`Prefect`/`Airflow` (✅ comparison article found this session: llms.astronomer.io/airflow-vs-dagster-vs-prefect)
- **Reproducible environments:** `Nix`, `Guix`, `devcontainers`, **`Dagger` (the CI tool — ⚠️ name collision with Dagger.jl, worth a footnote to avoid confusion)**
- **Incremental build systems** (directly analogous to reactive DAG): `Bazel`, `Tup`, `Nix` — content-addressed dependency graphs
- **Data versioning:** `DVC`, `Pachyderm`
- **Declarative-state-as-truth:** `Terraform` (state file ↔ real infrastructure — a cautionary tale about state/code drift, *exactly* your persistence risk)
- **Literate programming:** Knuth's WEB / `Weave.jl` (✅) / `Literate.jl`
- **Reproducibility-in-practice literature:** Sandve et al. "Ten simple rules for reproducible computational research"; Stodden on computational reproducibility; **Rule et al. "Ten simple rules for writing and sharing computational analyses in Jupyter"** (PLoS Biology); **Pimentel et al. on what goes wrong in notebook-based analysis** — all ⚠️ but directly relevant to "notebooks/worksheets as reviewable artifacts."

### 10.4 Typed objects with generated editors (your §3 opt-in editor model)

Prior art for **"type → editor" without a heavy SDK**:

- **Julia:** `show` / `display` dispatch, `Tables.jl` interfaces (✅), Makie recipe system, package extensions `[extensions]`/`[weakdeps]` (✅)
- **JSON Schema → forms:** `react-jsonschema-form`, **SurveyJS**, Formily, Pydantic + FastAPI form generation — the standard "derive UI from typed schema" pattern; ⚠️ specifics
- **Validation-as-property:** `pydantic`, `Pandera`, **Great Expectations** (✅ all three surfaced in search) — maps onto your "plugin ships common properties" idea
- **Other dispatch-as-extension precedents:** Rust traits (`Display`, `Serialize`), Haskell typeclasses, Clojure multimethods, Python duck typing/`__repr__`
- **Microkernel / plugin pattern:** Buschmann et al. *PoSA* ("Plug-in" pattern), Robert C. Martin's microkernel write-up, **OSGi**, **Eclipse plugins**, **LSP as a protocol boundary**, **WebAssembly plugin hosts** (Figma plugins as the modern UX reference). ⚠️ citations, ✅ concepts

### 10.5 Grid-editor implementation options for `show_visual_editor(::Reel)`

⚠️ license/status verification required on all:

- **AG Grid** — Excel-like; community vs commercial licensing
- **Handsontable** — closest to Excel feel; **commercial license**
- **Glide Data Grid** — canvas-based, very fast for large strips (reel strips can be 10⁴–10⁵ rows)
- **Univer / Luckysheet / x-spreadsheet** — open-source spreadsheet engines
- **Collabora Online / OnlyOffice** — full spreadsheet embedding
- **Julia-native:** Interact.jl (✅), Blink.jl, Loom.jl, Hyperscript.jl, Makie + Observables (✅)

**Design note:** a 100k-row virtual strip is a *performance* problem, not a rendering problem — that's an argument for a virtualized/canvas grid (Glide-class) over DOM grids.

### 10.6 Regulatory / model-governance analogies (strengthens your §1 & §14)

- **FRB SR 11-7, "Supervisory Guidance on Model Risk Management"** ⚠️ — the canonical framework for "opaque models must be inventoried, validated, and documented." **This is your strongest non-gaming analogy**: it's precisely the argument for project-as-source + headless parity, and it gives reviewers a familiar vocabulary.
- **SOX 404 / ITGC spreadsheet controls** ⚠️ — end-user computing controls; the finance-world version of your problem.
- **Knight Capital (2012), Mars Climate Orbiter** — ⚠️ cultural reference points for config/deployment and unit-error risk; use sparingly.
- **GLI-11/19 type-testing workflow** ✅ (standard) — the actual sequence is roughly: design → math model → simulation → config/math sheets → **RNG test + source-code review + type test** → submission. Mapping your artifact set onto this pipeline is what makes "regulator-readable" concrete rather than aspirational.

---

## Suggested next actions

1. **Verify the ⚠️ Panko citation** — it's the single highest-value empirical citation for §1, and I can't confirm the numbers.
2. **Read Salsa's design doc** before writing the reactivity ADR — it will settle incremental-vs-batch.
3. **Pull Math_Simulator + slotmath.org datasets** and diff their outputs against a closed-form implementation; that's your first real correctness oracle.
4. **Get Mead's payout-statistics chapter** — it's the only canonical-ish math reference surfaced so far, and everything else is web-tier.
5. **Resolve the physical-stop vs logical-stop question** (SteveKo837's README raises it explicitly) before defining the `Reel` type.
6. **Decide the volatility-index definition** and document it — there's no standard, and silence here is a review finding waiting to happen.

Want me to retry the deep research with narrower queries (e.g. just Panko's error rates, or Salsa's architecture), or start drafting the persistence ADR with the §9.2 round-trip invariant baked in?