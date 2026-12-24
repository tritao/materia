# Assembly timeline audit

**Wave 1 review, 2026-12-24.** Evidence marked **H** is `921dcfef2`, our mechanical editor. Evidence marked **U** is `87cfe9e57`, the unmerged upstream with HXON and the AEC changes. **P** is the [order probe](prototype/OrderProbe.hx), run on H.

**Recommendation.** Build a read-only **Relations** view of the accepted assembly, computed from its dependencies. Add occurrence suppression second. Leave the timeline to parts, and keep ArchKit out of both.

## What exists

| Concept | Where | Meaning of order |
| --- | --- | --- |
| Part features | H [DocumentHxd](../../../../core/cadkit/haxe/src/cadkit/parametric/DocumentHxon.hx) `timeline`, `moveTargets`, `toggleSource` | Partly semantic. References pull inputs forward. The last solid is the default output. |
| Recipe assembly | H [RecipeAssembly](../../../../manufacturing/machinekit/authoring/src/RecipeAssembly.hx) `build`, [AxisDriver](../../../../manufacturing/machinekit/authoring/src/AxisDriver.hx) `ordered` | None found for poses. Blocks are read by kind, then drivers are sorted by dependency. |
| Structural assembly | H [AssemblyMateSolver](../../../../core/cadkit/haxe/src/cadkit/modeling/AssemblyMateSolver.hx) `setup` | Semantic by accident. With nothing grounded, the first root holds still. |
| Undo | H [ProjectEditCoordinator](../../../../app/src/ProjectEditCoordinator.hx), [RecipeProject](../../../../app/src/RecipeProject.hx) `apply` | Chronological source snapshots. Never saved. |
| Document variants | U `core/projectkit/authoring/src/DocumentVariant.hx` | File order inside one variant. Unrelated overlays must agree. |

Rollback in a part is view state that adds no undo entry (H `HxdPartProject.showStep`). An assembly has no equivalent intermediate solid.

### Probe results

- **Order.** The fixture has 11 blocks, combining a concentric mate, a revolute joint, two chained face mates and a pattern. The authored order, its reverse and ten shuffles gave a maximum pose difference of 0. Generated hardware and nested links were not shuffled.
- **Identity.** The editor takes the first free suffix. `#f1` drove `#c3`. After a release and a new mate, `#f1` drove `#c2`. Face mates and patterns share the `f` prefix.
- **Omission.** Deleting a placed or referenced part is refused with `Unknown member #c3`. The message omits the block that refers to it.
- **Grounding.** Swapping two ungrounded structural occurrences changed which part moved. An explicit `grounded` removed the effect.

## Cases

| Action | Required result |
| --- | --- |
| Move a mated child above its parent in the source | Same poses and IDs. Possible today by editing the file. |
| Drag a mate earlier in a list | No such gesture. The solver has no such priority. |
| Reorder ungrounded structural occurrences | Refuse until one is grounded explicitly. |
| Edit a gap in a chain of mates | One source edit. Rebuild and show every downstream occurrence. |
| Edit a value driven by a formula | Refuse and link to the expression. |
| Suppress an unreferenced part | Remove its shape and part quantity. Keep its block, placement and ID. |
| Suppress a mate's child | The mate and any joint on it become inactive with the child. |
| Suppress a mate's parent or a pattern seed | Refuse and list the consumers. Never cascade silently. |
| Suppress pattern slot 2 | Existing `suppress = [2]`. Other slots keep their numbers. |
| Suppress `e1/c1` inside a linked assembly | Refuse. The linked document owns that part. |
| Suppress a mounting screw | Free its seat and drop its purchase line. |

## Four states to keep apart

1. **Hidden** affects display only. The structural `visible` field preserves physics and wiring.
2. **Suppressed** removes an authored occurrence from geometry, motion, interference and BOM.
3. **Configured pose** is a joint coordinate, held in a recipe `position` or `angle` field or a structural `state` block.
4. **Variant** is a separate file that changes blocks by ID.

Suppression belongs in the occurrence's own block. A variant can then set the same field, which avoids a configuration table.

## Relations view

- Use a dock tab beside the hierarchy, without a strip, slider, step numbers or rollback marker.
- Group rows by driven occurrence. Show the relation, its parent, driven axes and any joint or pattern.
- Selecting a row selects both parts. Offer **Depends on** and **Used by** highlighting.
- Put each `directed.` diagnostic on its relation.
- Sort by hierarchy and state that list order has no effect.
- Keep undo under **Edit**. Every assembly edit is currently labelled "Edit component", so pass a specific label through `RecipeProject.apply`.

### Refusal rules

Refuse an edit, with nothing changed, when any of these holds.

- The base revision is stale or another preview is open.
- A formula or a linked document owns the value.
- An active consumer would lose its input.
- The candidate has a cycle, a second driver or an ambiguous reference.
- The target has no authored block, as with a generated copy.

Each refusal names the target, the blocking relation and the document that can fix it.

## Where AEC differs

| ArchKit behaviour in U | Why the semantics must stay separate |
| --- | --- |
| `AssemblyEdit.move` reorders layers | Layer order is the physical build-up. Moving insulation changes the wall. |
| `RoomEdit.propose` lets source order break merge ties | Reordering rooms can change which ID survives a later merge. |
| `suppressStud` in `WallStudOverride` | It overrides a generated member and checks the bay end, so stale overrides fail. It owns no occurrence. |
| Alignments and dimension locks | Edits propagate through constraints in driver order. |
| `AssemblyPlan` and `WallGuide` stages | They derive a review order for kits and erection from storeys, roles and supports. CAD order must never feed it. |

An ArchKit "assembly" is a layered build-up, so shared UI must avoid that word without a qualifier. A real construction schedule needs its own activities and predecessors. Both domains can share source snapshots, stale checks, variants and refusal format.

## Risks

- **Reused IDs.** An upstream `set "f1"` finds its target by ID alone. After a delete and insert, that can be a different relation. ArchKit's `Authoring.reserve` also takes free suffixes. Fix allocation before variants or suppression refer to assembly relations.
- **Extra histories.** `HxdSession` holds its own undo stacks, and U `ArchCommandHandler` keeps 100 plans for headless use. The view must add no store.
- **Merge.** U has no `AxisDriver`, linked parts or patterns. Build on H, then carry the work through the HXON rename.

## First implementation

1. Add a read-only `AssemblyRelations` class beside [AssemblyView](../../../../manufacturing/machinekit/authoring/src/AssemblyView.hx). Derive rows, consumers and transitive effects from the accepted `RecipeDocument`. Reuse `DirectedPlacement`.
2. Show it through `RecipeDomain`, with selection and highlighting. Make no source changes.
3. Turn the probe into a regression test. Add fixed mates, nested links and BOM quantities to the shuffle.
4. Add specific undo labels.

Exit when each driven axis has exactly one row, shuffled sources give the same rows by ID, and reading leaves source, revision and undo unchanged.

**Second step.** Fix ID allocation, then add `active` to linked parts with the suppression cases above. Hardware and linked assemblies need seat, BOM and nested path tests first.

## Test evidence

These suites passed on 2026-12-24 from the test binary in the `materia-integration` worktree, built 31 seconds before the H merge commit. An exact match with H is unverified.

- `DesignProjectTests` covers mate chains, cycles and rejected edits. `NestedAssemblyTests` covers paths.
- `HxdDocumentSessionTests` covers `timelineDrag`, `timelineEdits` and `partTimeline`.
- `AssemblyConvergenceTests`, `PrismaticJointTests`, `RevoluteJointTests` and `JointControlTests` cover solving and joints.

The probe compiled against that worktree at H. U was read through git, with no U tests run. No UI was prototyped.

## Open decisions

1. Should deleted IDs be recorded in the document, or should new IDs be random?
2. Should structural files require an explicit ground, or should the editor write one on first edit?
3. Should suppression accept formulas? Start with literals.
4. May a parent assembly suppress a nested leaf through a path, or only through a variant of the linked file?

## Reproduce the order probe

From the repository root with the local SDK and desktop native libraries built, use the same CadKit library environment as the app tests.

```sh
p=app/plans/assembly-audit/timeline/prototype
HAXEON_NATIVE_READY=1 haxeon/scripts/haxeon build --project "$p" --compiler-only
LD_LIBRARY_PATH="$PWD/app/build/linux/app:$PWD/haxeon/out:$PWD/haxeon/out/sdk/bin:$CADKIT_OCCT_DIR/lib" \
  haxeon/out/sdk/bin/hl "$p/build/host/main.hl"
```

Check for twelve zero pose differences, the reused ID and the effect of explicit grounding. The probe prints observations and does not enforce a numeric tolerance.
