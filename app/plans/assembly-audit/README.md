# Decision record — Physical assemblies across Materia

**Proposed · 24 December 2026.** This review compares the mechanical editor at `921dcfef2` with upstream `87cfe9e57`. The two revisions were tested separately. The probes in this directory are research tools. They add no editor features.

## Decision

**Keep one editable source per domain. Share a read-only view of placed pieces where a consumer needs it.** Start with selection and quantities for one wall-hosted cabinet run. Use the existing ProjectKit definition and flattener for bounded groups. Keep domain adapters above both packages. Leave MachineKit authoring in place and defer a new assembly package.

A user selecting a cabinet side should see which cabinet and run it came from, where it sits and how many identical blanks are needed. Editing the run regenerates the sides. The building file owns the edit. The editor must never save a second set of generated panels.

| Owner | Responsibility |
| --- | --- |
| Haxeon and ComponentKit | Document edits, expression evaluation, typed definitions and overrides |
| ProjectKit | Project links, variant provenance and existing portable occurrence, frame and joint records |
| ArchKit, BIMKit and generators | Room and wall intent, layer build-ups, layout rules, machining, panel membership and construction order |
| MachineKit and CadKit | Mechanical recipes, engineering checks and procurement in MachineKit. Geometry operations, mates and kinematics in CadKit |
| Editor | Selection, dependency display, revision checks and the existing edit transaction |

## Evidence behind the decision

- [AEC projection](aec/README.md) generated four cabinets from one six-piece definition. The 24 physical panels use four part definitions. The test matched the viewport's placement arithmetic on horizontal and vertical walls. A freestanding square cabinet has four possible facings. Without an explicit facing, show its cut list and leave its world pose unresolved.
- [Boundary probe](boundaries/README.md) accepted 817 steel members as flat occurrences. Among rivets with resolvable endpoints it found 662 independent loops. It skipped 220 rivets. Keep these connections in FramingKit. Feeding each connection to a joint tree fails the single-parent rule.
- The **panelized** upstream M3 variant has 836 scheduled steel members. Expanding members, fasteners, boards and anchors would produce 4,111 occurrences, exceeding the 4,096 limit. Keep the whole-building index outside the mechanical solver. Expand by host on demand. A shop panel groups delivery items and does not by itself establish a coordinate frame.
- [Quantity reconciliation](quantities/README.md) matched the separate 817-member register to kits and stock. Only 444 marks were distinct. One physical piece may appear in multiple schedules. Its purchase must have one owner within the chosen revision and option.
- [Order probe](timeline/README.md) gave identical poses for all twelve orders of an eleven-block recipe. An ungrounded structural pair changed which part moved when its order changed. Keep part feature history. For assemblies, show dependencies and affected occurrences first. Do not assign execution priority to a drag in a list.

## Contract for the first consumer

1. **Identity.** Scope references to the project, document and accepted revision. Keep native identifiers as structured segments. An AEC piece uses storey, host and generator ID. A recipe leaf uses its occurrence path. Preserve the mapping to the source owner and part definition separately. Encode segments reversibly at the ProjectKit boundary because generator IDs can contain slashes. The prototype's delimiter substitution is local to its fixtures.
2. **Lifetime.** A reference identifies a slot in a revision. The order probe reused a deleted mate ID for a different child. Changing stud spacing also reused IDs at different locations. Drop stale previews and re-resolve selections. Before persisting cross-revision references, prevent silent ID reuse or verify ownership and reject ambiguous rebinding. Leave export identities unchanged.
3. **Placement.** Keep the local frame and host frame separate. Compose them once in millimetres. Borrow a world-space solid only for the life of its projection. A mirrored layout requires handedness information. Do not silently substitute a rotation.
4. **Quantities.** Report occurrence counts, distinct manufactured parts and purchases separately. A quantity needs its unit, revision, option and basis such as net, ordered stock or lot. Keep supply ownership explicit, including unresolved demand. A purchased kit includes its children. Suppressed slots contribute nothing. A hidden part still counts. Keep current domain schedules authoritative and derive reconciliation from them.
5. **Editing.** Route every change through its source owner. One accepted proposal produces one undo entry. A relations view adds no history. Suppressing a parent or pattern seed must identify its active consumers and refuse unsafe changes. Keep construction sequence independent of CAD features, file order and undo.

## Implementation order and acceptance checks

| Priority | Work | Evidence required before moving on |
| --- | --- | --- |
| 1 | Integrate the upstream HXON rename and layered variants in an isolated branch. | Open, edit, save and reopen a linked variant. Only the active layer changes. Editing a base refreshes clean dependants. A dirty dependant or stale disk snapshot cannot be silently overwritten. Retain the existing repoint, undo and conflict tests. |
| 2 | Resolve the upstream quantity discrepancies in a separate change. | Separate skirting from raft-edge layer lengths in UI and exports. Reconcile Z purlins against the roof schedule, or label the shop report's narrower scope. Do not add a second stock-loss allowance to ordered steel. |
| 3 | Pilot read-only selection and quantities for one wall-hosted cabinet run. | Select two distinct occurrences of one blank, rotate the host, extend the run and undo. Match all 24 initial poses and cut rows. Save only building intent. Check that purchased quantities stay unchanged. |
| 4 | Add a mechanical **Relations** view using the accepted assembly. | Show drivers, dependants and diagnostics. Inspecting relations must leave the source and undo stack untouched. Repeat the order test with fixed mates and nested links before enabling suppression. |

**Priority 1 complete through upstream `87cfe9e57`.** Linked assemblies retain the source layers for the assembly and its referenced parts. Saves use `writeDesign` to update only the active layer. `DesignProjectTests.linkedVariants` covers repeated saves, reopening, clean refresh, unsaved edits and an external comment change. All 11 selected editor groups, 27 ProjectKit authoring tests, MachineKit authoring checks and 9 occurrence tests passed. The order probe reproduced all six poses in every tested order.

**Wave 2 integration through upstream `c0a652f0a`.** Priorities 2 and 3 passed their pilot checks.

- The M3 house has 69.40 m of skirting. The other 117.87 m measures raft edge layers. Mixed schedules can show each separately or request their combined length.
- The Z roof house has 213 shop members and 28 bought-in roof members. The net mass reconciliation includes both routes. A single roof schedule now lists every purlin roof. PT04 applies to net shop steel. The pricing model has no ordered-mass input.
- The kitchen pilot reconciles 24 panels with 24 cut rows. On desktop, selecting the first and second left sides gave distinct centres. Turning the wall moved the second centre from (859, 330, 360) to (-330, 859, 360) mm. Shortening and extending the run regenerated the panels. Undo restored the four cabinets and cleared a selection on a removed panel.

Next, implement the read-only mechanical Relations view in priority 4. Keep the original probe results below as evidence for the design decisions.

**Extraction gate.** The first candidate for shared geometry code is solid intersection measurement in CadKit. Compare contact, tiny overlaps, invalid volumes and disjoint boxes before moving it. FramingKit and MachineKit currently apply different tolerances and engagement rules. Keep those policies local. Consider a separate shared adapter package only when a second consumer outside the editor requires the same projection.

## Verification

The four reports record the revisions and limitations. The boundary and order probes have since been removed. The consolidation reran the local boundary, occurrence and order probes and the upstream CSV reconciliation. The M3 geometry comparison used generated placement arithmetic, without rendering solids. Production integration, desktop verification and migrating saved files are outside this review.

See the [Wave 3 decision record](WAVE3.md) for reference safety, ownership and the Relations implementation gates.
