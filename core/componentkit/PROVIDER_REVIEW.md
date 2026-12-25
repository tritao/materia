# Independent review — component providers and assembly ownership

**Completed** — Claude Fable 5.2 reviewed the proposed ADRs and source at `2e61febf1`. This was a read-only source review. The tests below are acceptance criteria.

## Outcome

- **ADR 003 revised.** Keep one extension path using existing types and contracts. The servo mount currently binds a type, then CAD definition and evaluation independently look it up again. Removing the identity guard first could silently select the wrong implementation.
- **ADR 004 clarified.** The lug pair still constructs a mechanical assembly. A seed follower shares a local transform across CAD and runtime, but nested instances need a regression test. The published view carries authored poses alongside separate solved state and cannot reconstruct every source constraint.
- **Implementation order amended.** A registry parameter alone cannot isolate projects. CadKit dispatch is global by recipe ID, and the codec can silently retain the first type encoded. Complete [roadmap steps 7a and 7b](ROADMAP.md#consolidation-implementation-plan) before claiming external parity. Globally unique IDs alone would leave project selection process-wide.

## Original review brief

Review [ADR 003](ADR-003-component-providers.md), [ADR 004](ADR-004-assembly-architecture.md) and [the roadmap](ROADMAP.md) against the current source. Challenge the proposals. Give a read-only assessment and cite file paths and symbols. The [previous Fable review](../../app/plans/assembly-audit/PLACEMENT.md) examined assembly authoring semantics before these proposals.

Materia supports linked CAD parts, generated machinery, HXON component families and graphical assembly editing. The same source can contain ordinary project links and MachineKit recipes. The editor previews joint motion, rigid attachments and pattern followers. We want an external family to use the same public extension path as a built-in one, while keeping source authority and domain-specific rules intact.

1. Design the smallest clean-slate boundary. Which responsibilities should stay in Haxeon, ComponentKit, ProjectKit, CadKit, MachineKit and the editor? Identify any proposed abstraction that adds no value.
2. Trace the lug pair, servo mount and a seed-relative joint follower from source to published state. Where can schema binding, provider lookup, CAD evaluation, preview or export disagree? Distinguish current defects from future risks.
3. Can the existing registry serve external families without global selection leaking across projects? Identify what can be reused, what needs an adapter and which lookup should disappear first.
4. Compare a project-defined CAD family and an external executable provider. How should aliases, versions, trust, missing providers, overrides and connectors behave? Which decisions can wait?
5. Identify semantic differences that must survive consolidation. Test the proposal against world versus seed transforms, explicit zero versus omission, expression-driven placement and saved generated overlays.

Return a verdict for each ADR, ranked findings with evidence, the smallest first implementation, concrete tests and a deletion plan. Include one alternative with fewer changes and explain what evidence would justify a new package. Flag any recommendation that would require rewriting existing projects.
