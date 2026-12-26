# DeliveryKit

Cross-discipline AEC delivery, review, takeoff, costing, and procurement package.

`deliverykit` sits above `archkit`, `framingkit`, `codes-pt`, and `supplykit` so architectural authoring stays free of project-specific pricing, supply catalogs, and multi-discipline packaging.

## Modules

- `HousingMeasures` — project-level geometry, framing, enclosure, fitout, and service takeoffs with explicit `QuantityBasis`.
- `HousingCost` / `HousingPrices` — Pataias rate catalogue ([catalogs/pataias-pt.tsv](catalogs/pataias-pt.tsv)) and baseline/variant cost comparisons.
- `HousingSupplies` — bridges `Plan` and `HousingCost` to `supplykit.SupplyPlan` for shopping lists, allowance comparisons, and shared shipments.
- `HousingAccounting` — reconciles physical items, lots, bar cutting plans, and cost lines under the `supplykit.QuantityAccount` contract.
- `HousingBoards`, `HousingFloor`, `HousingOpenings`, `HousingFitout` — trade cutting layouts, supplier lots, and fitout schedules.
- `HouseCheck` — combined clash, steel connection audit, Portuguese code rules, and cost delta check.
- `HousingPackage` — writes a revision-hashed review folder (drawings PDF, steel registers, assembly manual, board/floor/service schedules, code checks, costs).
- `DeliveryCli` — CLI command runner used by `aec/framingkit/examples`.
