# Casa Pátio · Electrical and telecom layout

[Editable house](examples/housing-t2-m3.hxon) · [Board schedule](examples/housing-m3-board.csv) · [Cable register](examples/housing-m3-cables.csv) · [Quantities and costs](examples/housing-m3-electrical-costs.csv) · [Request text](PATAIAS-SERVICOS.md) · [Review package](HOUSING-M3-PACKAGE.md)

**Every cable now has a route an electrician can price and build: down the walls between the studs, and around the living room, hall and bedrooms in a hollow skirting.** It is a proposal. An electrical designer still has to confirm loads, protection and the telecom rules.

## How the cables run

1. Main runs go above the ceiling from the board to each room.
2. Each drop enters its wall just above the ceiling board and comes down between two studs. No steel needs a new hole.
3. One drop feeds the sockets of a room. The cable then goes from socket to socket in the skirting.
4. The oven, hob and dishwasher each have a conduit of their own from the board.
5. Above the ceiling, conduits that cross run in two layers 40 mm apart.

**Every power joint sits in a device's own box, so nothing is joined above the ceiling.** Switches and later lights join at a light, and sockets at the socket before them. All seven data cables run unbroken from the cabinet.

One 600 mm hatch in the laundry reaches the main runs and the fan ducts. No other ceiling needs one.

The skirting is 20 × 80 mm outside. Power and data run at separate heights, so ask for a product with a divider. The bathroom and laundry keep tile skirting.

## The two boxes

| Box | Space kept in the wall | Notes |
| --- | --- | --- |
| Electrical board | 360 × 640 × 100 mm | 36 spaces: 31 used and 5 free. A [36-space flush board](https://hager.com/pt/catalogo/catalog/product/download/id/VU36ET) of 348 × 631 × 95 mm fits |
| Telecom cabinet | 450 × 600 × 130 mm | Has its own socket. The telecom designer picks a product with 100 mm clear inside |

Both sit in the front wall between the entrance door and the living room window, each between two studs and flush with the plasterboard. About 60 mm of cavity is left behind the board and 30 mm behind the cabinet, so place the wool before the boxes.

## Circuits

Sheet E103 gives the electrician one page with breakers, cable sizes, spaces and lengths.

| Circuits | Breaker | Cable |
| --- | ---: | ---: |
| 01 and 02 lights, 12 fans | 10 A | 1.5 mm² |
| 03 to 05 sockets, 06 and 07, 09 and 10, 14 and 15 | 16 A | 2.5 mm² |
| 13 air conditioning | 20 A | 4 mm² |
| 11 oven | 25 A | 4 mm² |
| 08 hob | 32 A | 6 mm² |

These are usual starting sizes, not a calculation. Seven circuits share two residual current switches, arranged so that one trip never takes out all the lights. The other eight have their own. The 45 points need about 402 m of cable along the routes, before spare.

Circuit 14 feeds both bedroom air conditioners. The smallest units draw about 1 kW each at most, so 16 A is ample.

Fans have their own circuit because they protect the roof. The bathroom socket and heater stay at least 600 mm from the shower tray.

Data and TV has seven outlets. Three stand together behind the TV, each with its own 25 mm conduit, for data, coaxial and fibre. The dining area, kitchen and both bedrooms have one each. A 40 mm conduit leaves for the street and another for the roof.

## Portuguese rules

`rules-pt.csv` in the [review package](HOUSING-M3-PACKAGE.md) comes from the [Portuguese rules package](../codes-pt/README.md). It checks the model against the low voltage rules (RTIEBT, [Portaria 949-A/2006](https://data.dre.pt/eli/port/949-a/2006/09/11/p/dre/pt/pdf)) and the [ITED manual, 4th edition](https://www.anacom.pt/streaming/ManualITED4edicao_2019.pdf?contentId=1476941&field=ATTACHED_FILE). It helps the designer. It does not replace the signed project.

| Rule | Result |
| --- | --- |
| Voltage drop: 3% for lights, 5% for the rest | Passes inside the house. The cable from the meter to the board still has to be added |
| At most eight points on a circuit | Passes |
| Cable current | Passes. Heavy circuits have a conduit of their own. Only the lights and fans share |
| One data and TV outlet in each main room | Passes, provided each has a data and a coaxial socket |
| Cabinet with room for active equipment | **To confirm.** It needs 100 mm clear inside. The box is 130 mm outside, so it depends on the product |
| Socket in the cabinet | Passes |
| Main outlet group with two data, two coaxial and two fibre sockets, fed by three 25 mm conduits | Passes |
| 40 mm conduits from the street chamber and from the roof | Passes. The street end moves once there is a plot |

The lights are checked at 4 A a circuit, or 920 W, the fridge and hood circuit at 4 A, and the fans at 2 A. All other circuits are checked at their full breaker rating.

Lights and switches need a connector block in the box. The rules allow cables to continue from a device's own terminals only at sockets and some lamps built for it.

## Cost

| Line | Before | Now |
| --- | ---: | ---: |
| PT53 electrical conduit at €20/m | €2,910.03 | €4,777.42 |
| PT72 telecom conduit at €20/m | €732.60 | €1,836.07 |
| PT74 data and TV outlets at €90 | €450.00 | €630.00 |
| PT71 electrical points at €50 | €2,200.00 | €2,250.00 |
| **House, self-assembled** | **€129,140.90** | **€132,341.76** |
| Funding including reserve | €175,689.78 | €179,370.77 |

Before is the version with shared conduits, which did not meet the rules. The rate counts every metre alike, so several conduits laid side by side may cost less.

Every rate is a placeholder until an electrician quotes. The skirting rate starts from Hager's list price of €10.78/m for a 20 × 80 mm [base with two dividers](https://hager.com/pt/catalogo/produto/sl200801-base-rodape-sl-20x80-2-separadores) and its [cover](https://hager.com/pt/catalogo/produto/sl2008029016-tampa-rodape-sl-20x80-branco). The rest allows for corners, socket adapters and fitting. The hatch, both boxes and the longer cable list are not priced separately.

## Checks

The screen compares 444 service segments with the steel, openings, roof and each other, and finds no conflicts. It also checks that both boxes clear the wall steel and that the board has a tenth of its used spaces free.

The bedroom air conditioners shorten two conduits and the empty floor mat conduit adds one. Together they take €16 off the house, which the tables here and in the other cost documents do not show.

An earlier version of this page said the drops ran inside the walls. They were drawn 10 to 18 cm in front of them.

## Still open

- Loads, cable sizes, protection, earth and contracted power.
- The telecom cabinet product, the street connection and the roof entry through the panels.
- Air conditioner models. The [heating loads](HOUSING-M3-HEATING.md) give the sizes and the positions drawn. Some makers feed the outdoor unit instead of the indoor one.
- Which switches control the outside lights.
- Doorbell and smoke alarms.
