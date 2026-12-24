# Materia LGS roadmap

**Draft for review · 22 December 2026 · Framing baseline `9a07aea3a`**

The first milestone is [one editable house](HOUSING-PILOT.md). Use [Casa Pátio T2](examples/housing-t2.hxon), a single-storey long-term rental in Pataias, Portugal, with a small terrace. Start with supplier-machined loose parts assembled by our team. Compare the [kit and assembly budget](examples/housing-budget.html) with an installed offer. Prioritize robust, replaceable finishes and manufacturing simplicity. Confirm a local section catalog before pricing. Defer the carport. Exercise it from plan through framing and export review, then use the failures to order the backlog. A rectangular house can start now. General roof topology is the first platform change if the selected design needs intersecting roofs.

[Current workflows](README.md) · [FreeCAD port audit](FREECAD-PORT.md) · [FreeCAD source inventory](freecad-source-index.csv)

## Starting point

| Working today | Limits to keep visible |
|---|---|
| Catalog channels, configurable wall systems, stud edits, junctions, reinforcement, blocking, straps, sheathing and infill | Some FreeCAD options and assembly details remain unmatched. A profile in the catalog still needs supplier and process verification. |
| Solid-web floors, openings, bearing lines, rim repair, lattice joists, flat ceilings and suspension | Coverage varies by floor system. Exercise stairs, mixed supports and nonrectangular boundaries on specific projects. |
| Rectangular gable and mono-pitch cassettes, ridge hardware, eave seats and ties, layered covers on uninterrupted faces, tapered EPS, rectangular skylights and penetrations | The current cassette resolver requires explicit thickness. Complex faces, dormers and circular penetrations need further work. |
| Auto frame, connection audits, 3D inspection, foundation attachments, cut lists, machining CSV, takeoff, fabrication sheets and detailed IFC export | A verified fastener path establishes connectivity only. Capacity, compliance and machine acceptance have separate review steps. |

The historical port audit records which cases were compared against FreeCAD. Use the current tests and examples for implementation status. During the last roof-opening implementation, 146 framing tests passed in the shared worktree. A two-storey skylight example passed an IFC check for 474 members with 1,022 matched fasteners. The editor placement menu was tested in the shared worktree and depends on separate editor changes. The committed examples work through HXON.

## Delivery sequence

These are proposed LGS milestones. Version labels express order and carry no dates. Pull individual items forward when the pilot requires them.

| Milestone | Outcome | Evidence to advance |
|---|---|---|
| 0.1 · Connected framing | Current baseline and first house review | Reopen the pilot, revise an opening, reproduce the drawings and reconcile quantities and connections. |
| 0.2 · Roofs | Common face and edge model for dormers, hips and valleys | New roof examples pass geometry, connection and export checks. Existing gable and mono examples retain identity and quantities. |
| 0.3 · Building frame | Walls, floors, ceilings, stairs and transitions | A second house with an upper floor and stair opening resolves all selected bearing paths. |
| 0.4 · Connections | Reusable details, overrides and installation checks | Every supported detail has a drawing, hardware list, matching holes and a failing clearance case. |
| 0.5 · Engineering | Traceable analysis and design checks | An independent engineer reproduces benchmark cases and signs off the supported scope. |
| 0.6 · Design alternatives | Comparable layouts that respect fixed decisions | Compare alternatives on one house, retain manual overrides and explain rejected choices. |
| 0.7 · Envelope | Coordinated layers and optimized stock | Reconcile installed coverage, purchased stock, offcuts and waste for the pilot. |
| 0.8 · Manufacturing | One qualified machine and material combination | The manufacturer accepts sample files and measured parts match the issue within agreed tolerances. |
| 0.9 · Documentation | Revision-controlled shop and site packages | A reviewer traces a changed part across model, shop sheet, label, order and IFC. |
| 1.0 · Residential delivery | Repeatable design-to-fabrication workflow within a declared scope | A second operator can reproduce an independently reviewed pilot, including a change order and trial assembly. |
| Later · Services and delivery | Coordinated MEP, prefabrication, costing and site planning | Demonstrate a coordinated service route and a production lot through delivery and installation. |

## Twelve workstreams

### 1. Roof framing

1. Read the architectural roof as shared faces, edges and openings. Classify ridge, hip, valley, eave and rake edges. Give each joint a single owner and preserve face-local axes across edits.
2. Run existing rectangular gable and mono-pitch examples through that model first. Compare member IDs, orientation, EPS area, machining, hardware and IFC placement against the existing results.
3. Add circular service penetrations, then shed dormers with cheek walls, front wall, supported roof and complete header connections. Follow with gable dormers and valley details.
4. Add hips, valleys, unequal pitches, L and T plans, intersecting volumes and flat roofs. Finish overhangs, fascia, soffits and equipment supports.

For each family, test a valid edit, a rejected clearance case, a mirrored orientation and a saved issue. Flag unsupported geometry before applying Auto frame.

### 2. Walls

Complete configurable jamb packs, box headers, built-up posts, continuous and multiple tracks, offsets, optional omissions and slip tracks. Cover angled junctions, approximated curves, courtyards, parapets, dwarf walls and balcony edges. Extend hold-down and shear-wall detailing. Keep bearing intent editable and record its source.

### 3. Floors, ceilings and vertical circulation

Verify stair cuts and reinforcement, lattice openings and transverse bracing, floor continuity, cantilevers, balcony outriggers, transfer and built-up beams, mixed supports and irregular edges. Extend sloped and suspended ceilings, perimeter details and support-aligned lining joints. Include landing and stair framing in the connection graph.

### 4. Connections

Build a catalog of reusable templates for screws, bolts, nuts, washers, angles, plates, hangers, hold-downs, multi-member joints and steel-to-concrete details. Store participants, fastener pattern, machining, override reason and validation results together. Check edge distances, tool access and clashes. Generate detail sheets and exploded views from the same model.

### 5. Structural analysis and review

Start a separate audit of FreeCAD StructuralReview while the pilot runs. Record steel grades, gross and effective sections, restraints, tributary areas, load cases and combinations. Trace reactions through joists, trusses, walls, connections, anchors and foundations. Cover compression, bending, shear, buckling, deflection, vibration, uplift, bearing and lateral stability.

Agree the jurisdiction, standard editions, national annexes and benchmark calculations with the responsible engineer. Report assumptions, units, governing combinations, utilization and unsupported cases. Require independent comparison before relying on any design check.

### 6. Automatic framing and repair

Preserve authored choices during local regeneration. Offer alternative directions, spacing, profiles, reinforcement, bracing and anchor layouts. Compare steel mass, labor, cost and production constraints. Separate geometric placement from engineering recommendations until the corresponding checks are validated.

### 7. Envelope and panelization

Reconcile the FreeCAD assembly catalog and per-layer trim rules. Cover reveals, corners, external insulation, thermal breaks, membrane continuity, waterproofing, decking, roof sheathing and tapered insulation. Align board seams and fixings with supports. Optimize stock sizes, minimum pieces, joint staggering and reuse. Report installed quantities separately from procurement and waste.

### 8. Manufacturing and roll-forming

Extend the existing notch, swage, dimple, hole, chamfer and connection operations with bolt holes, double holes and tabs. Define tooling, feed direction, gauge limits, operation order and collision checks per machine. Add simulation, coil allocation, standard lengths, batching and scrap reports. Start with one supplier and controller revision. Evaluate Howick and FRAMECAD adapters against actual samples. Keep generic machining CSV available throughout.

### 9. Documentation and interoperability

Produce dimensioned panel sheets, connection details, erection views, labels, QR codes, stable numbering and revision comparisons. Add DXF, IFC classifications and property coverage, BCF issue exchange and scoped IFC reconstruction. Extend the existing IfcOpenShell-based verification with independent round-trip comparisons. Declare what survives each exchange.

### 10. Building services

Start with one pipe crossing several framed walls. Associate the route, reserved zones, holes, sleeves and conflicts with host members. Extend to electrical, plumbing, drainage, HVAC, equipment supports, rerouting and coordinated service drawings. Carry restricted zones into manufacturing.

### 11. Prefabrication and modular construction

Split walls, floors and roofs according to handling, weight and transport limits. Model panel joints, lifting points, temporary bracing, packing, factory assembly and site sequence. Add volumetric modules and evaluate specialist FreeCAD features such as ground formwork, fences and module frames against project demand.

### 12. Costing and construction management

Connect quantities to dated supplier prices, labor, machine time, waste and transport. Compare alternatives on the same cost basis. Link assemblies to crews, calendars, delivery lots and erection dependencies. Extend to 4D playback, progress and as-built reconciliation.

## Software boundaries

Keep architectural intent in BimKit and authoring in ArchKit. FramingKit owns the resolved member and connection model. SteelKit supplies sections. The LGS workbench handles interactive review. DrawingKit, ManufacturingKit and StockKit should consume common identities and units.

Extract separate analysis, connection, MEP or construction libraries when a second consumer or independent validation requires the boundary. Keep shared Haxeon work tied to measured needs such as incremental regeneration, geometry cost, typed plugin interfaces and large-model memory use.

## How to choose the next task

For each pilot issue record the source HXON, expected result, observed result, affected member IDs, severity, owner and regression test. Fix lost design intent, incomplete load-path representation, clashes and inconsistent outputs first. Rank other work by how often it blocks a real design. At each review update the evidence in this document and record any relevant FreeCAD comparison in the port audit.
