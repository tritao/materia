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
