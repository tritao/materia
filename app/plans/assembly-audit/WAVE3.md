# Decision record — Reference safety and assembly relations

Accepted for implementation against Materia `71ca671f9`. The five reviews used source inspection. Treat the hazards below as hypotheses until exercised by tests.

## Ownership

Keep authored intent in each domain. HXON owns the syntax and source edits. ProjectKit owns portable assembly structure and traversal. MachineKit owns mechanical relations and solver policy. ArchKit, BIMKit and FramingKit own building constraints and generated member safety. The editor owns per-tab history, selection, refresh and conflict messages.

A shared ID cannot distinguish reuse of a generated slot after regeneration. Keep references scoped to their document and accepted revision. Resolve a fresh selection after an edit or undo. Persist a reference only with enough evidence to check its target. A revision-local projection must never become a second source of design data.

## Implementation order and gates

1. **Save and refresh.** Compare the saved source of ordinary parts, buildings and assemblies and every layer of a variant before overwriting. Include comment-only edits and deletions. A conflict preserves disk, dirty state and undo. Save As can recover an ordinary document. Check inherited layers before saving a variant elsewhere. Carry snapshots through live reload. Keep pending dependency changes while an assembly has unsaved edits or a draft. Retry on reaching clean through save, undo or redo. Keep the last good geometry on failure and clear pending paths only on success. Exercise multiple saves and failed recovery. Atomic rename still leaves a check-to-write race.
2. **Reference integrity.** Verify that a face connector resolves to the face picked today. Test reordered descriptors, missing data and occupied names. Retain the stored connector when creating another. Check stud override spacing at generation as well as in the editor. Cover moves, suppression, direct HXON edits and wall resizing. Preserve old files and surface unknown provenance. A witness cannot reconstruct intent that was already lost.
3. **Occurrence provenance.** Resolve a selected path against the original assembly tree. Return the owning assembly, local occurrence and unprefixed definition. Repeated instances can share a source. Identically named definitions in separate assemblies stay distinct. Cover root, nested, missing and already-flat inputs. Resolve without mutating encoded source, solver inputs or placements. Bound wrapper-only expansion independently of the leaf limit.
4. **Relations.** Extend the accepted mechanical view with authored fixed, face, coaxial, joint and pattern relationships. Show drivers and dependants for a selected occurrence in the existing Inspector. Annotate a mate with its joint once. Skip suppressed children and guard traversal against cycles. Use the source resolver where available. Test nested ownership, ordering, undo, removal and unchanged source, history and projection during inspection. These edges describe dependencies. They do not determine execution order.

## Follow-up and limits

Keep one history per tab. Investigate replay compensation and publishing the accepted building and plan together separately. Consider extracting raw signed solid intersection volume into CadKit once contact, emptiness, tiny overlaps, invalid results and resource cleanup are pinned by both consumers. Keep tolerances and allowances local.

Defer a DesignKit package, universal graph, persistent cross-revision IDs, a shared quantity ledger and cross-document transactions. Revisit shared placement only after another consumer demonstrates compatible handedness and host coordinates. Verify asymmetric cuts and reflected placements against real geometry first.

## Implementation and verification

All four gates landed on the local integration branch. ProjectKit resolves paths against the original definition and stops expansion after 65,536 visits. The separate 4,096-part limit still applies. Mechanical HXON links already carry their own authored owner and part key. Their Relations view reads the accepted recipe directly because its solver definition is already flat. Nested links currently allow placements only.

The editor groups verified save conflicts and retries, face renumbering, nested ownership, relation navigation, opposing axes, mate reordering and joint annotations. The framing tests cover old overrides and changes in spacing. The integrated runs passed 246 FramingKit tests, 391 ArchKit tests, 834 ProjectKit assertions and ten selected editor groups. After restoring the interference command, the project editor group passed again. On the patterned-lug desktop fixture, selecting a copy and following its seed showed three active copies. Check interference reported six overlaps among 28 pairs.

A successful deferred refresh replaces that tab's history. A legacy stud override without recorded spacing can only be flagged for review. A file can still change between the final disk comparison and the atomic write. The dependency list follows authored mechanical rules only. It does not predict exact motion or infer a fabrication sequence.

## Integration follow-up

The merge through `0f38be88d` uses upstream's `ProjectPersistence`, `ProjectAssemblyController` and editor helpers. The tab owns the accepted state and undo history. Persistence checks the files behind that state before writing, and the session manager retries delayed refreshes. The building editor reads accepted text from the installed plan. A separate Code draft can still be invalid or unapplied.

`AssemblyRelations.impact(path)` groups reachable occurrences by whether an authored relation reaches them directly. A path reached both ways counts once as direct. The inspector shows active pattern copies and omits suppressed slots. These counts help a user inspect an edit. They cannot establish that deleting or replacing a part is safe. Those operations still need to check expressions, connector compatibility, source ownership and the result of regenerating the candidate.

Generated recipe edits keep a CadKit transaction open until the refresh succeeds. Cancelling a refused edit preserves the existing redo path. If regeneration fails during undo or redo, the recipe moves back to the editor's history position before reporting the failure. This recovery assumes CadKit can restore its own values. It cannot repair an exception inside CadKit's restoration itself.

Verification after integration covered 834 ProjectKit assertions, 27 project authoring tests, 396 ArchKit tests, 248 FramingKit tests and 13 selected editor groups. MachineKit ran separately after restoring the native collision dependency in the review checkout. Its missing-manifest regression checks the bearing designation, displayed dimensions and both history counts after each failure and retry. The editor tests used a compiler-only build with prebuilt native libraries. The generator built its native dependencies. The full editor suite and a desktop visual pass remain outside this check.
