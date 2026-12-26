# SupplyKit

SupplyKit records what we can buy and works out what to buy for a design. It knows nothing about houses or machines. The design says how much it needs.

It covers what we buy. Labour and whole budgets stay with the design. [StockKit](../../manufacturing/stockkit) is unrelated: it simulates cutting a block of material.

- [`SupplyCatalog`](src/SupplyCatalog.hx) loads and checks suppliers, products with their offers, and a general bill of materials from HXON.
- [`SupplyPlan`](src/SupplyPlan.hx) applies the bill of materials to one design, chooses the best offers and writes a shopping list.
- [`ShipmentPlan`](src/ShipmentPlan.hx) compares a shared shipment, such as a container, with buying the same goods nearby.
- [`SupplyAccounting`](src/SupplyAccounting.hx) tracks each physical item's `SupplyStatus` (`Supplied | Included | NotSupplied | Unresolved`) and explicit `QuantityBasis` (`Net | Ordered | Lot`) with unit, rejecting duplicate items and double-counted loss allowances.
- `SupplyMeasures` is what a design implements: a value for each measure, and which measures count things to buy.

[`HousingSupplies`](../../aec/deliverykit/src/HousingSupplies.hx) implements it for the Casa Pátio houses. The [example](examples/supplies.hxon) uses invented suppliers. Keep real offers in private files with the same shape.

## Catalogue

- **Files.** The main file imports the others, so suppliers, each product category and the bill of materials can be separate. References such as `#plasterboard` must exist.
- **Offers.** Enter the price as quoted, for one pack, and the VAT it already includes. Leave `price`, `vat`, `freight` or `duty` out until it is known. `freight` is the whole order to the site without VAT, in the offer's currency.
- **Packs and sheets.** `pack` is how many product units the price buys: 25 for a 25 kg bag. For a product sold per m², give the `width` and `length` of one sheet instead, such as `width = 1200mm length = 2500mm`. Add `pack` only when the price buys several sheets.
- **Items.** `amount` is the product units for each unit of `per`, waste included. `per` is a measure of the design. Without it the amount is for one design. `cover` names a measure in millimetres, such as a wall height, that a sheet should span without a joint. Say in `basis` what you assumed.
- **Shipments.** A `shipment` has the freight, the charges after the border and what fits in one load. An offer that names it needs the packed `volume` and `mass` of one pack, and no `freight` of its own.
- **Equipment.** A list with only fixed amounts needs no design.
- **Budget lines.** A part with a `cost` ID splits that line of a budget, in gross euros per unit: `labour`, and `sundries` for screws and other small items. The rest is materials.

## Choosing offers

- **Delivered cost.** Every offer takes the same steps: whole packs, VAT removed, currency converted, freight, duty on goods and freight, then VAT. If `vat` is left out, the full VAT is added to be safe.
- **Best offer.** A current price beats an old one, then the lowest delivered total wins. A price is old after 90 days or without a date. Offers marked `suitable = false` never win. Neither do imports without freight, or without duty from outside the EU.
- **Shipments.** Offers in a shipment never win alone. `ShipmentPlan` orders for 1, 2, 5 and 10 designs, pays for whole loads and splits them by space or weight. A product joins only if it saves money before freight.
- **Sheets.** The shopping list counts the sheets to order from the area and its waste, and says which need a joint. It does not lay out the cuts.
- **Gaps.** The shopping list names anything the design counts that no item buys, such as a window of a new size. It also names the items this design does not need. An unknown measure is an error.
