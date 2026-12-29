# BuildingKit

Cross-discipline AEC building delivery, review, takeoff, costing, and procurement package.

`materia-building` sits above `materia-arch`, `materia-framing`, `codes-pt`, and `materia-supply` so architectural authoring stays free of project-specific pricing, supply catalogs, and multi-discipline packaging.

## Modules

- `BuildingBudget` — unified multi-storey building takeoff, 6-category materials/waste/labour budget, optional Pataias rate-sheet comparison, and reconciled `materia.supply.QuantityAccount`.
- `HousingMeasures` — multi-storey building geometry, framing, enclosure, fitout, and service takeoffs with explicit `QuantityBasis`.
- `HousingCost` / `HousingPrices` — Pataias rate catalogue ([catalogs/pataias-pt.tsv](catalogs/pataias-pt.tsv)) and baseline/variant cost comparisons.
- `HousingSupplies` — bridges `Plan` and `BuildingBudget`/`HousingCost` to `materia.supply.SupplyPlan` for shopping lists, allowance comparisons, and shared shipments.
- `HousingAccounting` — reconciles physical items, lots, bar cutting plans, and cost lines under the `materia.supply.QuantityAccount` contract.
- `HousingBoards`, `HousingFloor`, `HousingOpenings`, `HousingFitout` — trade cutting layouts, supplier lots, and fitout schedules.
- `BuildingCheck` — combined clash, steel connection audit, Portuguese code rules, and unified cost delta check.
- `BuildingPackage` — writes a revision-hashed review folder (combined & per-sheet PDF/A-2b drawings, vector SVG & CAD R12 DXF sheets, pure-data IFC4 STEP `model.ifc`, steel registers, assembly manual, board/floor/service schedules, code checks, budgets, costs).
- `BuildingCli` — CLI command runner used by `aec/framing/examples`.
