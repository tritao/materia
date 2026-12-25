# Assembly consolidation study for linked parts and machines

**Decision · 2026-12-25.** [The placement review](assembly-audit/PLACEMENT.md) supersedes the migration proposals below. Keep separate source editing and generated-project configuration. Share evaluated records and verified operations. This study preserves the original proposals and comparison results.

**Follow-up · 2026-12-24.** The [cross-domain decision record](assembly-audit/README.md) covers the newer HXON upstream, AEC evidence and recommended implementation order. The original baseline below is historical.

**Proposed · 2026-12-23.** Source audit at `9e48ad019`. The current branch contains the linked-part editor. Upstream through `10b6ef419` has no competing assembly changes in the three commits since the common base. The migration below is prospective.

**Recommendation.** Keep authored HXON and generator code as inputs. Publish one evaluated assembly per accepted revision, using ProjectKit's existing definition and state. Reuse CadKit and MachineKit for solving and analysis. Keep the directed placement rules until equivalence tests justify retiring each one. The first implementation should be a read-only projection of the lug pair and a mixed assembly, followed by an on-demand interference check.

This extends [component ownership](../../core/componentkit/ADR-001-component-authoring.md) and [project ownership](../../core/componentkit/ADR-002-project-and-feature-authoring.md). Preserve the distinction between [mates, joints and closures](../../docs/concepts/modelling/assemblies-and-mates.md). A placement constraint alone does not authorize simulated motion.

## What runs today

| Input | Load, solve and edit path | Authority on save |
| --- | --- | --- |
| [Linked lugs](../examples/lug-pair.assembly.hxon) and [recipe motor mount](../templates/motor.assembly.hxon) | [ProjectFiles](../../core/projectkit/authoring/src/ProjectFiles.hx) resolves direct part links. [ProjectDocumentSession.openDesign](../src/ProjectDocumentSession.hx) routes `assembly` and `components` to [RecipeDocument.loadRegistered](../../manufacturing/machinekit/authoring/src/RecipeDocument.hx). [RecipeProject](../src/RecipeProject.hx) stages CAD and purchase BOM, validates the candidate and installs one undoable source edit. | The original recipe HXON owns occurrences, formulas and placements. The desktop assembly save path requires linked parts and a project path. Each part owns its feature graph. |
| [ProjectKit bracket](../../core/projectkit/examples/bracket-assembly.assembly.hxon) | [AssemblyHxon](../../core/projectkit/src/materia/hxon/AssemblyHxon.hx) binds the [structural schema](../../core/projectkit/schemas/assembly.schema.hxon) and produces `AssemblyDefinition`, `AssemblyStateRecord` and metadata. [HxonDocumentSession.openAssembly](../src/HxonDocumentSession.hx) supports staged source edits. The project route above does not call it. | Its own HXON document owns occurrences, connectors, joints, couplings, mates and saved configuration. Structural data alone does not supply the linked part solids. |
| Generated machine | [MachineAssembly](../../manufacturing/machinekit/haxe/src/machinekit/assembly/MachineAssembly.hx) owns components and engineering relationships. [MachineAssemblyQueries](../../manufacturing/machinekit/haxe/src/machinekit/assembly/MachineAssemblyQueries.hx) exposes the derived definition and calls CadKit for default poses. [ProjectAssemblyMates](../src/ProjectAssemblyMates.hx) adds picked connectors, mates and converted joints to the generated definition. | Generator inputs own generated members. The project scene record owns the editor overlay and saved state. Preserve these files until an explicit conversion is available. |

### Two boundaries to fix

1. **Document selection.** The motor and bracket both use `assembly` and `.assembly.hxon`. The recipe contract uses version 1 and dynamic recipe aliases. The structural schema defaults to version 13 and has a fixed vocabulary. The suffix, root and a missing version cannot distinguish them. A document can pass manifest checks yet reach the wrong compiler.
2. **Occurrence coverage.** [RecipeAssembly.build, validate and write](../../manufacturing/machinekit/authoring/src/RecipeAssembly.hx) put generated hardware into MachineAssembly. A recipe `fixedMate` becomes a fixed joint. Linked parts live in a separate list and share CadKit subgraph definitions by part ID. A linked-only assembly skips MachineAssembly validation. After machine placement, [AxisDriver](../../manufacturing/machinekit/authoring/src/AxisDriver.hx) positions linked CAD instances. A machine-only integrity check therefore misses linked-to-linked and linked-to-machine pairs. A CAD instance appearing in the viewport does not imply purchase BOM membership.

## What can be reused

| Capability | Verified source and current limit | Next use |
| --- | --- | --- |
| Interference | [SceneCollision](../src/SceneCollision.hx) provides interactive distances and highlighting using collision geometry or boxes. [AssemblyIntegrity](../../manufacturing/machinekit/haxe/src/machinekit/assembly/AssemblyIntegrity.hx) checks rest overlap, engineering allowances and sampled sweeps. [PosedParts.commonVolume](../../manufacturing/machinekit/haxe/src/machinekit/assembly/PosedParts.hx) rejects disjoint boxes and intersects solids. | Reuse the volume query for linked pairs. Preserve machine-specific tolerances and allowances. Keep approximate proximity, measured volume and sampled motion separate in the UI. |
| Constraint health | [AssemblyMateSolver](../../core/cadkit/haxe/src/cadkit/modeling/AssemblyMateSolver.hx) reports free motion, implied and unsatisfied constraints. AxisDriver detects duplicate writers and cycles. | Map both to source selections. A free input field is not a measured physical degree of freedom. |
| Dragging | [ProjectAssemblyDrag](../src/ProjectAssemblyDrag.hx) previews a solver state. [RecipeHandles](../src/RecipeHandles.hx) edits authored coordinates. | Share preview and cancel behavior. Commit the owning parameter or state according to the source. |
| Fasteners | [JointFasteners](../../manufacturing/machinekit/haxe/src/machinekit/assembly/JointFasteners.hx) derives hardware for supported joints. [Motor mount](../../manufacturing/machinekit/tests/authoring/motor-mount.hxon) already seats screws. | Require mounting and hole information before deriving hardware. A selected cylinder supplies no thread, material or purchase specification. |
| Patterns | [Linear](../../core/cadkit/haxe/src/cadkit/parametric/features/LinearPatternFeature.hx) and [polar](../../core/cadkit/haxe/src/cadkit/parametric/features/PolarPatternFeature.hx) features repeat part geometry. | Assembly repetition still needs stable member IDs, suppression and BOM rules. Reuse transform math where applicable. |
| Nesting | MachineAssembly includes, [definition flattening](../../core/projectkit/src/materia/assembly/AssemblyDefinitionFlattener.hx) and hierarchical BOM exist. ProjectFiles resolves direct linked parts. | Add bounded recursive assembly links and cycle diagnostics before offering nested file editing. |
| Motion | [AssemblyDefinition](../../core/projectkit/src/materia/assembly/AssemblyDefinition.hx) supports tree joints, limits, couplings and closures. [AssemblyMateJoints](../../core/cadkit/haxe/src/cadkit/modeling/AssemblyMateJoints.hx) infers and converts eligible mates. | Require an explicit conversion. Cylindrical is currently a closure type. Free twist plus free travel does not create a cylindrical tree joint. |

## Proposed ownership and execution

- **ProjectKit** owns portable occurrence identity, definition, connectors, relationships and configuration state. Keep its dependency direction independent of CAD handles, UI and machine catalogs.
- **MachineKit authoring** resolves recipe parameters, linked geometry references and placement intent. Adapt the existing [RecipeProjection](../src/RecipeProject.hx) to expose a read-only definition, state and occurrence lookup. Keep source locations, typed reference data and geometry access beside the projection. Avoid another serialized graph. Leave `components`-only authoring on its existing path.
- **CadKit** owns shape evaluation, frame conversion, constraint solving and kinematics. [CompiledAssembly.solveDefaultPoses](../../core/cadkit/haxe/src/cadkit/modeling/CompiledAssembly.hx) evaluates the joint tree and checks closures. Explicit geometric mate solving uses AssemblyMateSolver. Calling the former alone cannot replace AxisDriver.
- **MachineKit** retains engineering validation, component reconstruction, manufacturing, allowances, procurement and BOM policy. A linked part can own geometry without a catalog entry. Preserve mechanical metadata alongside the portable view.
- **The editor** owns accepted revisions and history. Reuse the existing project transaction. A candidate resolves sources, builds geometry, solves, validates and prepares outputs before publication. Discard failed candidates and their native handles. Keep previous geometry, source, selection, BOM and history. Diagnostics identify the source document, occurrence path, offending relation and field where possible.

Use the manifest document ID and authored occurrence path as the lookup key. Map to the derived occurrence ID explicitly. Repeated instances may share geometry while keeping separate poses and selections. Resolve named faces on the current definition, build local connector frames, and apply each occurrence transform once. CAD instance shapes returned by the current editor are already in world space. Keep millimetres and degrees at the recipe boundary, convert angles to radians for solving and positions to metres for the viewport. Respect the structural document's declared length unit.

### Solver equivalence rules

| Authored operation | Required behavior before replacing its implementation |
| --- | --- |
| Literal or expression placement | Preserve field presence, formula ownership and the roll, pitch, yaw composition order. The solver must leave explicitly driven coordinates intact. |
| Recipe fixed mate | Preserve named connectors, one parent and the existing fixed joint. Do not add a second geometric constraint for it. |
| [Face mate](../../manufacturing/machinekit/authoring/src/FaceMate.hx) | Recompute the world-axis outer supports after orientation changes. Drive one child coordinate and preserve the others. A general planar mate can also rotate a part. |
| [Concentric mate](../../manufacturing/machinekit/authoring/src/CoaxialMate.hx) | Resolve both persistent faces. Preserve the shortest alignment, explicit reversal, transverse reference, signed twist, selected trimmed ends and signed depth. Omitted twist or offset differs from explicit zero. Preserve the independent travel coordinate on inclined axes. |
| Generated overlay or structural mate | Retain its own authored IDs, state and grounding. Do not project solved world poses back as new source placements. |

The general solver grounds the first root when no root is explicitly grounded. A directed recipe may place the child first and use different parents on different axes. Grounding one root cannot encode that behavior. Preserve the directed constraints for these cases. Evaluate orientation before supports, then the existing coordinate dependencies. Each relation has one active solver. Compare alternatives on copies in tests. If an equivalent CadKit constraint is missing, keep the exact evaluator and document its inputs. Never silently retry a rejected edit with a different solver.

## Migration sequence and exit tests

Each milestone should be independently reviewable. Keep source conversion separate from solver changes.

### 1. Publish one read-only assembly view

- [ ] Extend the recipe projection with the existing portable definition and state, plus a lookup from each occurrence to its source and current CAD instance. Start with linked lugs, then recipe hardware, then one mixed fixture with a linked child and hardware parent. Preserve machine definitions, joints and connectors. Add linked definitions once per referenced part. Record which placements are evaluated by directed rules so consumers can distinguish evaluated poses from editable constraints.
- [ ] For this first projection, expose linked instances as roots with authored initial placements. Put their solved frames in the transient state’s root poses. Keep the directed relationships in the source with a mapping to their occurrence IDs. Reconstruct world poses through [AssemblyState](../../core/cadkit/haxe/src/cadkit/modeling/AssemblyState.hx) and compare them to CAD. Never export this evaluated snapshot as a lossless structural assembly or enable unconstrained simulation of these roots. The original source remains necessary to regenerate constraints.
- [ ] Compare every published world frame with the accepted CAD instance. Reorder the child before the parent, repeat one part twice, edit the shared part, then undo and reopen. Assert distinct occurrence IDs, shared geometry, unchanged purchase quantities, and no mutations from reading. Compare orientation by transformed basis vectors and translation in millimetres. Use the existing fixture tolerances.
- [ ] Exercise missing and ambiguous faces, invalid links, cyclic drivers and allocation failure paths where injectable. A failed refresh must leave the prior view usable. Keep handles valid only for the owning revision. No file format or save changes in this milestone.

### 2. First consumer — Check interference

- [ ] Add an explicit action on an accepted revision. Enumerate unordered solid pairs once and cache bounds once per occurrence. Call the existing common-volume routine after broad-phase rejection. For a borrowed CAD shape, use an owned clone before wrapping it in a disposable Part. Release temporary solids on every exit. Keep native work off the per-frame drag path.
- [ ] Keep existing MachineKit allowances for hardware pairs. Share the pair policy if needed rather than copying the private integrity loop. For pairs involving linked geometry, apply a documented volume tolerance. Report both IDs, measured mm³ and any allowance. Missing geometry or failed booleans give an incomplete result. A skipped pair cannot count as clear.
- [ ] Reuse viewport selection and highlighting. Keep the report advisory, outside undo and save. Invalidate it on edits, refresh, undo, redo or a pose change. Discard stale asynchronous results. Verify disjoint parts, touching faces, overlapping boxes with disjoint solids, a known positive volume, a mixed pair, an allowed mechanical mesh and a failed intersection. Monitor the [existing scale fixtures](../../manufacturing/machinekit/tests/authoring-scale/README.md) before considering automatic checks.

### 3. Resolve the document contract explicitly

- [ ] Add one resolver at the project load boundary for the two existing contracts. Use explicit contract metadata for new ambiguous cases. For legacy inputs, classify recognized structural and recipe blocks with their supported versions. Reject conflicting or ambiguous inputs with a source diagnostic before running generators. Never select by suffix alone or treat a failed validation as permission to try another compiler.
- [ ] Route open, refresh and reopen through the same decision. Use the bracket, motor, lug pair and deliberately ambiguous documents as routing tests. Structural documents without geometry should expose a clear capability diagnostic. Test lossless no-op save, comments, unknown-version rejection, formulas and document IDs.
- **Superseded.** Target one public assembly authoring contract based on ProjectKit structure with optional domain bindings. Keep the recipe registry and catalogs outside ProjectKit. Prototype a lossless mapping of aliases, type inheritance, explicit overrides, link IDs and mate references before choosing its version. Keep legacy readers and save back through the original owner. Offer conversion only as an explicit copy with a reference map and equivalence report. Do not write a second editable copy of generated data into the scene overlay.

### 4. Share solving, diagnosis and dragging

- [x] Compare CadKit and directed placements on supported fixtures. Start with fixed joints and simple aligned cylinders. Add crossed dependency chains, tilted and reversed axes, both end choices, zero and omitted values, driven fields, rejected cycles and missing supports. Check edit effects and diagnostics as well as final poses.
- **Rejected after comparison.** Route equivalent constraints through CadKit. Report unresolved directed dependencies separately from numerical solver diagnosis. Put any necessary generic solver extension in CadKit only after demonstrating a failing equivalence case. Remove superseded code and its dispatch together once all its consumers pass.
- [ ] Share selection and preview with the existing drag tools. Commit a single source edit for an authored parameter or a single state edit for a configuration. Cancel, rejected drags and stale previews must leave no history entries. Verify editor overlays still survive generator refresh.

#### What converged and what stays distinct

[AssemblyConvergenceTests](../tests/src/tests/AssemblyConvergenceTests.hx) compares the directed rules with CadKit on copies of the linked lugs and motor mount.

| Relation | Result |
| --- | --- |
| Recipe fixed joint | One solver already: MachineKit solves it through CadKit kinematics, which reproduces the CAD poses before and after an edit. |
| Face mate | Matches a planar mate only for a level child with a grounded parent. A tilted child is an unresolved support for the face mate, while the planar mate rotates it. |
| Concentric mate | Matches a coaxial mate only for aligned cylinders with a grounded parent and omitted twist and offset. It differs in grounding, explicit zero twist or offset, the insertion side, and the pose after tilting the parent. |

No directed relation is routed through CadKit, and CadKit gained no extension: each matching case stops matching after an ordinary edit, so routing it would need a second solver chosen at run time.

- **Diagnosis.** Diagnostic codes starting `directed.` are unresolved dependencies: `cycle`, `driver` (a second writer of a coordinate), `support`, `reference` and `travel`. No numerical solve produced them. Invalid authored input keeps its `assembly.` code. Numerical diagnosis (free motion, conflicts, redundancy) is `AssemblyMateSolveResult`, for geometric mates only.
- **Scene drags.** Mate and joint drags share [ProjectAssemblyDrag](../src/ProjectAssemblyDrag.hx): one preview of the live configuration, and one configuration edit on release. An edit, undo, refresh or load under a drag drops it without history.
- **Recipe handles.** [RecipeHandles](../src/RecipeHandles.hx) stays separate. It previews one occurrence and commits an authored source edit, not a configuration.

### 5. Expand authoring after convergence

The editor supports [motor mounting screws](../README.md#placing-motor-mounting-screws) and explicit conversion of eligible concentric mates to [sliding](../README.md#making-a-concentric-mate-a-prismatic-joint) and [rotating](../README.md#making-a-concentric-mate-a-revolute-joint) joints. The mate defines the initial pose. A declaration adds motion through ProjectKit and `AssemblyMateJoints.convert`.

[Linked-part patterns](../README.md#patterning-a-linked-part) and [nested assemblies](../README.md#linking-a-whole-assembly) share occurrence paths. Selection identifies an individual leaf, the first path segment owns its declaration, and the part document ID groups quantities across paths. Suppressed slots and assembly containers contribute no parts. Linked geometry contributes no purchased hardware.

The inspector now supports [pattern previews and edits](../README.md#editing-patterns-in-the-inspector), [subassembly insertion and placement](../README.md#editing-links-in-the-inspector), [joint limits, dragging and removal](../README.md#joint-limits-removal-and-dragging), and [through bolts on drilled flanges](../README.md#placing-through-bolts-on-a-drilled-motor-flange). Pattern drafts and joint drags use the accepted assembly revision. A stale preview cannot overwrite a change to a linked assembly. The combined regression lives in `SubassemblyEditorTests.patternAndLink`.

Remaining work includes pattern and link removal, structural and face-mate conversion, and motion-aware clearance checks. Extend nested content beyond placements only after testing how repeated paths affect motion, suppression and purchase ownership. Verify references through save, rename and reopen before retiring compatibility readers.

## Regression suites to extend

| Boundary | Existing tests |
| --- | --- |
| Source contracts and routing | [ProjectKit HXON](../../core/projectkit/tests/src/AssemblyHxonTests.hx), [HXON sessions](../tests/src/app/HxonDocumentSessionTests.hx), [design host](../tests/src/tests/DesignHostTests.hx) |
| Placement, undo and publication | [Design projects](../tests/src/tests/DesignProjectTests.hx), [recipe validation](../../manufacturing/machinekit/tests/authoring/src/ValidationPipeline.hx), [generated mates](../tests/src/app/MatesAndPressBrakeProjectTests.hx) |
| Solver behavior | [Mate solver](../../core/cadkit/haxe/tests/MateSolverSmoke.hx), [drag](../../core/cadkit/haxe/tests/AssemblyDragSmoke.hx), [loops](../../core/cadkit/haxe/tests/AssemblyLoopSmoke.hx), [nesting](../../core/cadkit/haxe/tests/AssemblyNestingSmoke.hx) |
| Engineering checks | [Assembly integrity](../../manufacturing/machinekit/tests/src/AssemblyIntegrityTests.hx), [joint fasteners](../../manufacturing/machinekit/tests/src/JointFastenerTests.hx) |

**Completion criterion.** The same occurrence identity and accepted pose reach the viewport, inspector, interference checks and downstream engineering consumers. Every editable value has one source owner. No feature needs to maintain a private copy of assembly state or infer intent from a mesh.
