# Casa Pátio · M3 with a Z purlin roof

[Z roof house](examples/housing-t2-m3-z-roof.hxon) · [Settings for both houses](examples/housing-z-roof.hxon) · [Quantities and costs against M3](examples/housing-m3-z-roof-costs.csv) · [M3 house](examples/housing-t2-m3.hxon) · [Savings review](HOUSING-M3-SAVINGS.md)

**This roof saves about €5,900 with a hired crew, or €2,100 if the team assembles the frame.** It replaces 604 light roof members with 8 purlin pieces, 2 beams, 6 posts and 12 ceiling carriers. The rooms, walls, panels and roof slope stay the same. An engineer has not checked it.

## The roof

| Part | Section | Quantity |
| --- | --- | ---: |
| Purlins, three lines on each slope | Z 150 × 2.0 mm galvanised | 69.1 m · 336 kg |
| Beams over the living room, at x = 3.6 and 7.2 m | IPE 160, 4.35 m each | 137 kg |
| Posts between beams or walls and purlins | IPE 160 offcuts | 6 · 44 kg |
| Ceiling carriers, about every 1.2 m | C 90 × 0.84 mm | 49.0 m |

- Purlins span 3.6 m between the gables, the beams and the two bedroom walls. The panels span about 2.1 m between purlins.
- The beams sit on the wall heads above the ceiling, so no room loses height. They miss the window and door below.
- The roof edge drops by about 150 mm. Less fascia is needed, and the insulated rim halves to 6.0 m².
- Small omega sections were too flexible for the 2.1 m between purlin lines. The ceiling uses the light C section already used in the house.
- Two living room cable trunks bridge the beams. The kitchen pipes and one telecom run move sideways to miss the posts.

### Where the steel is counted

The shop registers cover the walls only, because this roof is bought in and has no machining schedule. Net mass, before stock loss:

| Scope | Listed in | Members | Net kg |
| --- | --- | ---: | ---: |
| Shop | `cut-list.csv`, `kit-list.csv` | 213 | 1,527.17 |
| Roof | `roof-steel.csv` | 28 | 578.55 |
| **All steel** | `steel-reconciliation.csv` | **241** | **2,105.72** |

`steel-reconciliation.csv` splits these by supply route, profile and use, and counts each member once. The manufacturing, production and assembly reports show the same table.

## Cost

Gross, with 23% VAT.

| Line | M3 | Z purlins | Change |
| --- | ---: | ---: | ---: |
| Lattice roof steel and its stock loss | €4,874 + €235 | — | −€5,109 |
| Purlins, fitted, at €6.26/kg | — | €2,106 | +€2,106 |
| Beams and posts, fitted, at €3.77/kg | — | €684 | +€684 |
| Ceiling carriers, fitted, at €12/m | — | €588 | +€588 |
| Roof rim | €784 | €362 | −€422 |
| Pipes and conduit | | | +€23 |
| **House, team assembles** | **€133,012** | **€130,882** | **−€2,130** |
| Hired assembly | €5,116 | €1,352 | −€3,764 |
| **House, hired crew** | **€136,148** | **€130,254** | **−€5,894** |

Under the 6% VAT route in the [savings review](HOUSING-M3-SAVINGS.md), the finished house comes to about **€112,540**, or €110,640 without wardrobes. Leaving out the appliances as well brings it to €107,640, under the €110,000 target.

**Most of the hired saving is labour, and that part is the least certain.** The catalogue spreads assembly hours evenly over every steel member. It leaves only 42 hours for the 217 wall members. If the crew saved no hours at all, the 6% price would be about €115,790. Ask for one price to supply and erect the walls and this roof together.

Purlin and beam rates come from CYPE's Portuguese price generator for [cold-formed roof steel](https://geradordeprecos.info/obra_nova/Estruturas/Metalicas/Estruturas_para_coberturas/EAT010_Aco_enformado_em_frio__em_estrutura.html) at €4.07/kg and [hot-rolled beams](https://geradordeprecos.info/obra_nova/Estruturas/Metalicas/Vigas/Aco_em_vigas.html) at €2.45/kg, before VAT. Both add 25% for a small job. The carrier rate is an allowance. Engineering, lifting and fixing lots are unchanged.

## The one-bedroom house

The [T1](examples/housing-t1-z-roof.hxon) uses the [same settings](examples/housing-z-roof.hxon). It needs one beam, because its east wall is where the T2 has the second.

| Part | T2 | T1 |
| --- | ---: | ---: |
| Purlin pieces | 8 | 7 |
| Beams | 2 | 1 |
| Posts | 6 | 3 |
| Ceiling carriers | 12 | 8 |

| T1, budget figures | Lattice roof | Z purlins | Z purlins and [workshop panels](examples/housing-t1-workshop.hxon) |
| --- | ---: | ---: | ---: |
| Self-assembled frame | €112,825 | €111,128 | €111,417 |
| Hired crew | €114,596 | €110,195 | €110,578 |

## The three-bedroom house

The [T3](examples/housing-t3-z-roof.hxon) uses the [same shared settings](examples/housing-z-roof.hxon) and adds an IPE 200 centre beam across the 5.7 m living/hall opening (`b1` to `b18` on the `b16` line) plus an IPE 160 east beam on the `b15` line, keeping every purlin bay at 3.6 m.

| Part | T3 |
| --- | ---: |
| Purlin pieces | 9 |
| Beams | 3 (2 × IPE 160, 1 × IPE 200) |
| Posts | 9 |
| Ceiling carriers | 14 |

| T3, budget figures | Lattice roof | Z purlins | Z purlins and [workshop panels](examples/housing-t3-workshop.hxon) |
| --- | ---: | ---: | ---: |
| Self-assembled frame | €145,262 | €143,471 | €143,844 |
| Hired crew | €149,103 | €143,173 | €143,665 |

## Before choosing it

1. An engineer must size the purlins, beams and posts, and check uplift, twisting and roof bracing. The lattice roof braced the walls in ways this model does not replace.
2. The beams and posts put point loads on the wall frames. Those walls may need extra studs.
3. Connections, packers, hangers and the cuts through the roof rim are not modelled. The assembly manual and fixing lists cover the walls only.
4. The [steel quote request](PATAIAS-RFQ.md) asks for both roofs. Choose after the prices arrive.
5. The roof also works with [workshop wall panels](HOUSING-M3-PANELS.md#with-the-z-purlin-roof).

The service screen finds no clashes in 441 route segments. The only steel overlaps are the purlin ends passing through the roof rim, which is cut around them.

## Reproduce

```sh
base="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-m3-z-roof.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --steel "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
haxeon/scripts/haxeon run --project aec/archkit/ifc -- "$house" z-roof.ifc
```

`roof-steel.csv` in the package lists every purlin, beam, post and carrier. The [variant format](../../core/projectkit/authoring/README.md#document-variants) works for any HXON design.
