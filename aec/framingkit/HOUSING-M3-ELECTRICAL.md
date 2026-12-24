# Casa Pátio · Electrical and telecom layout

[Editable house](examples/housing-t2-m3.hxon) · [Board schedule](examples/housing-m3-board.csv) · [Cable register](examples/housing-m3-cables.csv) · [Quantities and costs](examples/housing-m3-electrical-costs.csv) · [Request text](PATAIAS-SERVICOS.md) · [Review package](HOUSING-M3-PACKAGE.md)

**Every cable now has a route an electrician can price and build: down the walls between the studs, and around the living room, hall and bedrooms in a hollow skirting.** It is a proposal. An electrical designer still has to confirm loads, protection and the telecom rules.

## How the cables run

1. Main runs go above the ceiling from the board to each room.
2. Each drop enters its wall just above the ceiling board and comes down between two studs. No steel needs a new hole.
3. One drop feeds the sockets of a room. The cable then goes from socket to socket in the skirting.
4. Kitchen appliances share one 40 mm drop and a run behind the base units.

**Every power joint sits in a device's own box, so nothing is joined above the ceiling.** Switches and later lights join at a light, and sockets at the socket before them. All five data cables run unbroken from the cabinet.

One 600 mm hatch in the laundry reaches the main runs and the fan ducts. No other ceiling needs one.

The skirting is 20 × 80 mm outside. Power and data run at separate heights, so ask for a product with a divider. The bathroom and laundry keep tile skirting.

## The two boxes

| Box | Space kept in the wall | Notes |
| --- | --- | --- |
| Electrical board | 360 × 640 × 100 mm | 36 spaces: 31 used and 5 free. A [36-space flush board](https://hager.com/pt/catalogo/catalog/product/download/id/VU36ET) of 348 × 631 × 95 mm fits |
| Telecom cabinet | 450 × 600 × 100 mm | Size, ventilation and power supply still need the telecom designer |

Both sit in the front wall between the entrance door and the living room window, each between two studs and flush with the plasterboard. About 60 mm of cavity is left behind them, so place the wool before the boxes.

## Circuits

Sheet E103 gives the electrician one page with breakers, cable sizes, spaces and lengths.

| Circuits | Breaker | Cable |
| --- | ---: | ---: |
| 01 and 02 lights, 12 fans | 10 A | 1.5 mm² |
| 03 to 05 sockets, 06 and 07, 09 and 10, 14 and 15 | 16 A | 2.5 mm² |
| 13 air conditioning | 20 A | 4 mm² |
| 11 oven | 25 A | 4 mm² |
| 08 hob | 32 A | 6 mm² |

These are usual starting sizes, not a calculation. Seven circuits share two residual current switches, arranged so that one trip never takes out all the lights. The other eight have their own. The 44 points need about 408 m of cable along the routes, before spare.

Fans have their own circuit because they protect the roof. The bathroom socket and heater stay at least 600 mm from the shower tray.

Data and TV outlets went from three to five, with a second one in the living area and one in the kitchen.

## Cost

| Line | Before | Now |
| --- | ---: | ---: |
| PT53 electrical conduit at €20/m | €3,370.85 | €2,910.03 |
| PT72 telecom conduit at €20/m | €576.60 | €732.60 |
| PT74 data and TV outlets at €90 | €270.00 | €450.00 |
| PT36 tile skirting at €12/m | €832.80 | €181.63 |
| PT78 hollow skirting at €22/m | — | €1,193.81 |
| **House, self-assembled** | **€128,723.08** | **€129,140.90** |
| Funding including reserve | €175,209.28 | €175,689.78 |

Every rate is a placeholder until an electrician quotes. The skirting rate starts from Hager's list price of €10.78/m for a 20 × 80 mm [base with two dividers](https://hager.com/pt/catalogo/produto/sl200801-base-rodape-sl-20x80-2-separadores) and its [cover](https://hager.com/pt/catalogo/produto/sl2008029016-tampa-rodape-sl-20x80-branco). The rest allows for corners, socket adapters and fitting. The hatch, both boxes and the longer cable list are not priced separately.

## Checks

The screen compares 290 service segments with the steel, openings, roof and each other, and finds no conflicts. It also checks that both boxes clear the wall steel and that the board has a tenth of its used spaces free.

An earlier version of this page said the drops ran inside the walls. They were drawn 10 to 18 cm in front of them.

## Still open

- Loads, cable sizes, protection, earth and contracted power.
- The telecom cabinet size, its power supply, the street connection and the number of outlets.
- Power and position of the outdoor air conditioning unit.
- Which switches control the outside lights.
- Doorbell and smoke alarms.
