# Package boundaries for a shared physical assembly

**Wave 1 architecture review, 2026-12-24.** *Local* is `921dcfef2`, with the mechanical editor. *Upstream* is `87cfe9e57`, with the HXD to HXON rename and newer AEC work. They split at `501c6eb6d`. Links open local files.

## Recommendation

Create no assembly package. Move one function, measured solid overlap, down into CadKit. Join the two domains with a read-only adapter in the app. Finish the upstream merge first, because it changes who owns a saved file.

The premise needs evidence. A search of the ArchKit and BimKit core sources and schemas found no block that places a machine or an equipment document, in either revision. Mechanical and building assemblies share a word, a CAD kernel and an authoring library. In [`bimkit.core.Assembly`](../../../../aec/bimkit/core/src/Assembly.hx) the word means a stack of wall layers. In upstream `aec/framingkit/src/AssemblyPlan.hx` it means packing and erection order. [`AssemblyDefinition`](../../../../core/projectkit/src/materia/assembly/AssemblyDefinition.hx) describes a kinematic tree.

## Dependencies today

Arrows mean "depends on". Both revisions have these main edges.

```mermaid
graph TD
  app --> authoring[machinekit.authoring]
  app --> archkit
  app --> fgeo[framingkit.geometry]
  app --> bgeo[bimkit.geometry]
  authoring --> machinekit --> cadkit --> projectkit
  authoring --> componentkit
  archkit --> componentkit
  archkit --> framingkit --> bcore[bimkit.core]
  fgeo --> framingkit
  fgeo --> cadkit
  bgeo --> bcore
  bgeo --> cadkit
```

The direction is sound. The layering lint passes on both revisions. No AEC source imports `materia.assembly` or MachineKit. The lint would still accept a FramingKit dependency on ProjectKit, which sits lower.

`framingkit.geometry` sits below `machinekit` in [the layer table](../../../../materia.workspace.toml), so AEC cannot reuse MachineKit's overlap code where it is.

## Comparison

| Concern | Mechanical | AEC |
| --- | --- | --- |
| Identity | Authored ID or generated path. [Lug pair](../../../examples/lug-pair.assembly.hxon) has `c1` and `c2`. Nested leaves become `c1/…`. | Walls may derive IDs from room contact ([`WallIdentity`](../../../../aec/archkit/src/WallIdentity.hx)). Members derive theirs from role, such as `b1/d1/header`. A topology change can retire an ID. |
| Placement | Six-value `placement`, or a pose driven by mates ([`AxisDriver`](../../../../manufacturing/machinekit/authoring/src/AxisDriver.hx)). | Calculated from rooms, walls and roof faces. Members use wall, floor or cassette coordinates. |
| Connection | Named frames on a definition. One tree parent per part, plus closures. | A `Rivet` names two members, a grip and an axis, and drills both ([`ConnectionPattern`](../../../../aec/framingkit/src/ConnectionPattern.hx)). |
| Configuration | Type and occurrence overrides, plus saved joint state. | Opening types and rules. One Studio window gives different geometry in walls of different depth. No joint state. |
| Source owner | The assembly file owns placement. Each part file owns its features. | The building file owns intent. [`ResolvedFraming`](../../../../aec/framingkit/src/ResolvedFraming.hx) is rebuilt for each accepted building. |

## Probe results

[`probe/`](probe/src/BoundaryProbe.hx) reads a real house and offers its steel to ProjectKit's validator. The local M2 and upstream M3 houses gave the same counts.

| Measurement | Result |
| --- | --- |
| Members accepted as flat occurrences | 817 |
| Rivets, of which join two hosts | 1766, 184 |
| Distinct connected member pairs | 1392 |
| Independent loops in those pairs | 662 |
| Rivets as tree joints | Rejected, "multiple tree parents" |
| Members and rivets as occurrences | 2583 of the 4096 allowed |
| Member ID `d1/header` inside a nested assembly | Rejected, because `/` separates path levels |

A list of members fits. The connections do not. No choice of parents removes 662 loops, so the joint model would need at least that many closures. The probe skips 220 rivets whose endpoints are named by rule. Including them could only add loops. All poses are identity, so placement is untested.

## What can be shared

| Candidate | Decision |
| --- | --- |
| Type inheritance and overrides | **Already shared.** [`OpeningTypes`](../../../../aec/archkit/src/OpeningTypes.hx) and [`RecipeDocument`](../../../../manufacturing/machinekit/authoring/src/RecipeDocument.hx) both use `ComponentContract`. |
| Project files and undo | **Already shared** through `ProjectFiles` and [`ProjectEditCoordinator`](../../../src/ProjectEditCoordinator.hx). |
| Solid overlap | **Extract to CadKit.** [`PosedParts.commonVolume`](../../../../manufacturing/machinekit/haxe/src/machinekit/assembly/PosedParts.hx) and [`SolidInterference.overlap`](../../../../aec/framingkit/geometry/src/SolidInterference.hx) intersect the same `Part` type. |
| Pair policy | **Keep separate.** MachineKit allows thread and gear engagement and reports volumes above 0.001 mm³. FramingKit's cutoff is 0.000001 mm³, and its group check throws on the first clash. |
| Selection, highlighting, clash lists | **Adapt in the app.** `InterferenceSolid` in [`InterferenceCheck`](../../../../manufacturing/machinekit/haxe/src/machinekit/assembly/InterferenceCheck.hx) exists only locally and already needs just an ID and a borrowed world shape. |
| Mates, joints, solvers | **Keep mechanical.** |
| Rivets, bearings, machining stations | **Keep in FramingKit.** |
| Occurrence IDs | **Keep native.** Share a reference made of document ID and native path. |

## Failure modes

1. **Saving flattens a variant.** Upstream `DocumentVariant` composes several files, and `writeDesign` saves only the top one. The local assembly branch in [`ProjectDocumentSession`](../../../src/ProjectDocumentSession.hx) writes its whole source with `AtomicWrite.text`. If the merge keeps that call, saving a variant assembly replaces the small file with the composed text.
2. **Stale linked geometry.** Local refresh matches the saved path to the linked file. A linked variant also depends on its base and overlays, so saving a base would leave dependent assemblies unchanged. `LinkedDocument.parts` keeps text only and loses the list of files.
3. **A clean merge that does not compile.** 38 paths changed on both sides. Local-only files such as `NestedAssembly` import `materia.hxd`, which upstream renamed to `materia.hxon`.
4. **Changed IFC identity.** [`Materialize.tag`](../../../../aec/bimkit/geometry/src/Materialize.hx) seeds IFC GUIDs from building and source IDs. Renumbering members as shared occurrences would change exported products.
5. **Two owners.** Saving derived studs as occurrences would let an edited stud disagree with its wall.

Items 1 to 3 are predictions from source. No merge was attempted.

## Migration

| Step | Work | Verify |
| --- | --- | --- |
| 0. Merge | Adopt HXON. Route assembly saves through `writeDesign`. Carry variant files with linked parts. | Layering lint and ProjectKit authoring tests pass. New tests edit a linked variant and check that only its file changes, then edit its base and check that the assembly refreshes. |
| 1. Extract | Add overlap and box rejection to CadKit. Both kits call it and keep their cutoffs and policies. | [`InterferenceTests`](../../../tests/src/tests/InterferenceTests.hx), [`AssemblyIntegrityTests`](../../../../manufacturing/machinekit/tests/src/AssemblyIntegrityTests.hx) and [`WallInterferenceTests`](../../../../aec/framingkit/geometry/tests/src/WallInterferenceTests.hx) pass with unchanged expectations. |
| 2. Adapt | In the app, list placed solids from `RecipeProjection` and from framing, with native references. Read only. | The lug pair and one framed wall corner give the same pairs as their own checks. Closing or editing either document invalidates the list. |
| 3. Decide | Continue only for an approved workflow, such as a machine in a workshop. Link it by document ID and place it as one rigid item. | Reopen, move and undo keep both sources intact. Existing IFC GUIDs stay the same. |

Stop after step 1 if no cross-domain workflow is approved. A new package is justified when a second headless consumer, such as IFC export or the MCP server, needs the step 2 adapter. [`cadbridge-bim`](../../../../manufacturing/machinekit/cadbridge/bim/haxe/cadbridge/bim/WallBridge.hx) is the precedent for a narrow bridge above both domains.

## Test evidence

| Check | Local | Upstream |
| --- | --- | --- |
| Layering lint | Pass | Pass |
| Boundary probe | 4 pass | 4 pass |
| ProjectKit authoring | 15 pass | 26 pass |
| ProjectKit | Pass, 771 assertions in the main suite | Not run |
| ComponentKit | 4 pass | Not run |

CadKit, MachineKit, FramingKit geometry and app suites need native builds and were not run, so the overlap comparison comes from reading source. To repeat the probe, pass a Haxeon checkout already built at the pin of that revision.

```sh
probe/run.sh 921dcfef2 /path/to/haxeon aec/framingkit/examples/housing-t2-m2.hxd
probe/run.sh 87cfe9e57 /path/to/haxeon aec/framingkit/examples/housing-t2-m3.hxon
```

## Open decisions

1. Which user task needs a machine and a building in one document?
2. Should the building or a separate site document own a machine's position?
3. Should a linked variant refresh when any of its files changes? This review recommends yes.
4. Should both domains use one overlap cutoff? Keep both until fixtures near the limits are compared.
5. Should lint forbid AEC kits from using `materia.assembly`?
