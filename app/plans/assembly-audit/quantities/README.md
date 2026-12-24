# Quantities, purchases and costs

**Wave 1 review · 2026-12-24.** `HEAD` is `921dcfef2`. `M3` is upstream `87cfe9e57`, which renames HXD to HXON. Paths marked M3 exist only there. Nothing here changes production code.

**Recommendation.** Keep the existing schedules and add one rule. Within a revision and a chosen option, every physical part has exactly one supply disposition, and every total states its unit and its basis. All the totals can be derived from the accepted model, so a ledger has nothing to own yet.

## What exists

| Quantity | Source | Counts | Unit |
| --- | --- | --- | --- |
| Occurrences | [AssemblyView.partQuantity](../../../../manufacturing/machinekit/authoring/src/AssemblyView.hx), HEAD only | Active linked leaves by part document | piece |
| Purchases | [BomDocument.procurementView](../../../../manufacturing/machinekit/haxe/src/machinekit/assembly/BomDocument.hx), same in both | Make and Buy lines with their use paths | piece, m, m2, kg, l |
| BIM layers | [QuantitySchedule](../../../../aec/bimkit/core/src/QuantitySchedule.hx) | Every layer of every element | m, m², m³, kg |
| Framing | [SteelFraming.cutList](../../../../aec/framingkit/src/SteelFraming.hx), M3 `ManufacturingAudit` | Members after design | mm, kg |
| Cabinets | [BaseCabinets.parts](../../../../aec/cabinetrykit/src/BaseCabinets.hx) | Six blanks per cabinet | mm |
| Stock | [ExtrusionStockPlan](../../../../manufacturing/machinekit/haxe/src/machinekit/extrusion/ExtrusionStockPlan.hx), [WallBoardLayout](../../../../aec/framingkit/src/WallBoardLayout.hx), M3 `ProductionPlan` | Bars and sheets to order | mm |
| Cost | [HousingCost](../../../../aec/archkit/src/HousingCost.hx), [SourcingPlan](../../../../tools/suppliers/haxe/src/sourcing/SourcingPlan.hx) | Rates times measures, offers times BOM lines | EUR, minor units |

`BomDocument` already has the right shape. It keeps the full tree, marks pieces included in another purchase and derives the order from the tree. Extend that idea to AEC.

## One stud, traced

Wall `b1`, right jamb of door `d3`, in the M3 copy of `housing-t2-m2.hxon`. Files are in `aec/framingkit/examples/`.

| Step | Record | Value |
| --- | --- | --- |
| Part | `housing-part-register.csv` | `10/b1/d3/jamb-end`, mark D3-JR, 2,997 mm, 9.387 kg |
| Kit | `housing-kit-list.csv` | K3-1 |
| Stock | `housing-batches.csv` | Bar B6-14, 12 m, starts at 3,010 mm beside two more studs |
| Cost | PT02 in `housing-m3-costs.csv` | €37.17 of €6,047.08 for 1,527.04 kg |

The stud appears in four files and is bought once. All 817 members reconcile across register, kits and bars. Their 2,673.90 kg equals PT02 plus PT03. Join on storey, host and member, because only 444 marks are distinct.

## Where totals go wrong

| Trap | Evidence | Rule |
| --- | --- | --- |
| Stock loss counted twice | Bars order 2,872.98 kg of channel, 259.86 kg above net. PT04 separately adds 5%, or 133.69 kg | Price ordered steel without PT04, or net steel with it |
| Stock loss too low | The fixed-bar plan needs 126.16 kg more than PT04 allows, about €517 | Choose the supply route before trusting PT04 |
| Mixed bases | PT16 prices 117.56 m² net board. The pooled plan buys 128.88 m². PT56 prices ordered roof panels | Name the basis on every measure |
| Alternatives added together | `housing-envelope-cuts.csv` holds two complete board plans. M3 quote lots 1A to 1D all contain the wall steel | Total one option at a time |
| Group totals repeated on rows | Summing `kit_kg` by row gives 19,960 kg | Sum part rows only |
| Lots hiding detail | PT39 covers cabinets that also have 24 blanks on three sheets. PT05 covers 1,874 listed fixings | The lot owns the purchase and the schedule explains it |
| Extrusions listed twice | [ExtrusionSchedule](../../../../manufacturing/machinekit/haxe/src/machinekit/extrusion/ExtrusionSchedule.hx) lists each member as a BOM piece and `ExtrusionStockPlan.purchases` buys bars for the same members | Bars replace member lines in an order |

### Defects to fix

1. **Skirting is overstated in M3.** `QuantitySchedule` now adds the raft edge length once per layer. `QuantityExport`, `ScheduleTable` and `QuantityPanel` label the total as skirting. The M3 house reports 187.27 m. Its skirting is 69.40 m. The cost model reads its own measure and is unaffected.
2. **Z purlin steel is missing from shop totals in M3.** `ManufacturingAudit.resolve` reads walls, floors and cassettes. The Z roof has 28 more parts weighing 578.55 kg, listed only in `roof-steel.csv`. Costs do include them, in PT75 to PT77.
3. **Linked parts have no supply status.** The nested fixture has seven active lugs and zero purchase lines. This is documented, yet nothing tells the user that seven lugs still need making.
4. **Offers lack a unit and pack size.** `SourcingPlan` multiplies the BOM quantity by a unit price and truncates to whole cents. A box of 100 screws or a price per bar cannot be expressed.
5. **Registers lack a revision.** The kit and fixing lists carry one. The part register, bars and cut list do not. M3 steel has already moved by 0.13 kg since the committed register.

## Paths, repeats and nesting

- **Identity** is the document ID plus the occurrence path, such as `e2/c1` or `f1/3`. Marks, labels and part numbers are attributes.
- **Repeats** each count once. A pattern's `count` includes its seed.
- **Suppressed slots** contribute nothing and keep their number, so `f1/2` never becomes another part.
- **Containers** contribute nothing while their leaves are supplied separately. If an assembly is bought whole, the container is the purchase and its leaves are `IncludedIn` that occurrence.
- **Owner scope** needs care before hardware can nest. `BomDocument` requires the owner in the same assembly node. [Bom.lines](../../../../manufacturing/machinekit/haxe/src/machinekit/component/Bom.hx), used by [RecipeProject](../../../src/RecipeProject.hx), accepts an owner anywhere.

## Proposed contract

A derived record, rebuilt for each accepted revision and never edited.

| Field | Meaning |
| --- | --- |
| `revision`, `option` | Source hash and the chosen alternative |
| `path`, `item` | Physical leaf and its definition or part number |
| `quantity`, `unit` | Reuse `BomQuantity` |
| `basis` | `net`, `ordered` or `lot` |
| `disposition` | `Supplied(line)`, `IncludedIn(owner)`, `NotSupplied` or `Unresolved` |

- **Keep `machinekit.bom` version 1 unchanged.** Put the new fields in a view beside it.
- **Start with adapters** for linked leaves, framing members and cabinet blanks. Move the type to ProjectKit once two of them share it.
- **BIM layer measures stay outside coverage.** Wall cavity area, for example, keeps the space taken by studs, while `WallInfill` removes it.
- **Kits, wall panels and loads group parts.** They never supply them.
- **Author only three facts.** These are supply intent on a linked part, unit and pack on an offer, and basis on a measure.
- **Convert units in the adapters.** Cut schedules use mm and `BomCut` uses m. Steel kg means nominal blank mass, before holes.

Reconsider a ledger when the project must remember placed orders, deliveries or reserved offcuts. The model cannot regenerate those.

## Repeatable checks

```sh
python3 app/plans/assembly-audit/quantities/check_quantities.py
```

[The script](check_quantities.py) runs in under a second and only reads committed M3 files. It checks part coverage, mass, every bar offset, fixings, boards, cabinet blanks and cost lines. It also injects five errors and confirms each is caught. Its lug case uses the seven paths asserted in [NestedAssemblyTests](../../../tests/src/tests/NestedAssemblyTests.hx).

Add these to the real suites, in this order.

1. Skirting length equals the skirting category when a raft edge exists.
2. Audit mass equals all resolved steel, including purlins.
3. Every active leaf has one disposition, and unresolved leaves appear in the inspector.
4. Suppress, restore, repeat and nest a part, then compare paths with supply lines.
5. An ordered basis with a loss allowance is rejected.

## Test evidence

| Run | Result |
| --- | --- |
| Reconciliation script on M3 files | Passed, five of five injected errors caught |
| `NestedAssemblyTests`, `DesignProjectTests` (includes patterns), `SubassemblyEditorTests` | Passed |
| `FastenerPlacementTests`, `FastenerStackTests`, `ExtrusionLibraryTests` | Passed |
| M3 `ProductionPlanTests` and `ManufacturingAuditTests` with two temporary probes for defects 1 and 2 | 9 passed |
| M3 CabinetryKit tests | 3 passed |

The HEAD groups ran from a copy of the app test program already built in the integration worktree. No source there is newer than that build. M3 ran in a temporary export. `BomDocumentTests`, `ProcurementTests` and the sourcing checks were only read, because they need a long native build. The merged tree is untested.

## Open decisions

1. Does a linked part declare supply intent in its own document? I suggest yes, with an override per occurrence for customer-supplied parts.
2. Will the steel supplier quote net, bar or coil quantities? This decides whether PT04 stays.
3. Does PT33, the ceiling lot, already include the framing priced in PT77?
4. Should M3 merge before this work? I suggest yes. The BOM core matches in both revisions, while linked parts, patterns and nesting exist only at HEAD.
