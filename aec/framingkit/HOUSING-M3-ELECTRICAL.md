# Casa Pátio · Electrical and telecom layout

[Editable house](examples/housing-t2-m3.hxon) · [Quantities and costs](examples/housing-m3-h01-costs.csv) · [Request text](PATAIAS-SERVICOS.md) · [Review package](HOUSING-M3-PACKAGE.md)

**The model now has a complete set of points for electricians to price.** It is a proposal. An electrical designer still has to confirm loads, protection and the telecom rules.

## What was added

| Circuit | Points | Reason |
| --- | --- | --- |
| 01 | Entrance and terrace lights | Safe access at night |
| 03 | Hall socket | Cleaning and a router or lamp |
| 11 | Oven below the hob | Heavy load on its own circuit |
| 12 | Bathroom and laundry fans | They protect the roof, so other circuits can be off without stopping them |
| 13 | Living room air conditioning | Matches the simple heating option in the request |
| 14 | Electric heating in both bedrooms | Same option |
| 15 | Bathroom socket and heater | Both are more than 600 mm from the shower tray |
| Telecom | Cabinet by the entrance, one data and TV outlet in the living room and each bedroom | Kept in separate conduits from power |

The house has 44 electrical points on 15 circuits, plus the board. The original 33 did not move. Sheet E101 shows power and E102 shows telecom.

Routes run above the ceiling and drop inside walls. The clash screen covers 204 service segments against the steel, openings, roof and each other, with no conflicts.

## Cost

| Line | Before | Now |
| --- | ---: | ---: |
| PT71 electrical points at €50 | €1,650.00 | €2,200.00 |
| PT53 electrical conduit at €20/m | €2,288.85 | €3,370.85 |
| PT72 telecom conduit at €20/m | — | €576.60 |
| PT73 telecom entry, cabinet and certification | — | €600.00 |
| PT74 data and TV outlets at €90 | — | €270.00 |
| House, self-assembled | €125,644.48 | **€128,723.08** |
| Funding including reserve | €171,668.89 | **€175,209.28** |

Every rate is a placeholder until an electrician quotes. PT26 now covers only the board and testing, because PT71 took over its share for the points. That split leaves earlier models at the same total.

## Still open

- Cable sizes, breakers, earth and contracted power. The model measures conduit, not cable.
- Power and position of the outdoor air conditioning unit.
- Which switches control the outside lights.
- The street connection and any extra telecom outlets the rules require. Both depend on the plot and designer.
- Doorbell and smoke alarms.
