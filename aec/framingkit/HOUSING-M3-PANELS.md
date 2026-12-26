# Casa Pátio · Walls made in the workshop

[Panel house](examples/housing-t2-m3-panels.hxon) · [Settings for both houses](examples/housing-panels.hxon) · [Panel register](examples/housing-m3-wall-panels.csv) · [Cable register](examples/housing-m3-cables.csv) · [Steel request](PATAIAS-RFQ.md) · [Services request](PATAIAS-SERVICOS.md) · [With the Z purlin roof](examples/housing-t2-m3-workshop.hxon)

**The walls can arrive as 23 panels with insulation, finish, windows, wool, part of the plasterboard and cables. They all fit an ordinary lorry, and the heaviest is about 800 kg.** The rooms do not change. The extra steel costs about €370 if the team assembles the frame, or €490 with a hired crew. Workshop space, racks and lifting are not priced. An engineer has not checked it.

**Build one trial panel before committing to the plasterboard.** Even with everything fitted, 53 of the 105 m² of board inside the outside walls must wait for the site, because the crew needs to reach the fixings.

## The panels

| Walls | Panels | Largest | Heaviest |
| --- | ---: | --- | ---: |
| Front | 2 | 6.08 × 3.0 m | 797 kg |
| Two sides | 8 | 2.7 × 3.87 m | 393 kg |
| Back | 4 | 3.68 × 3.0 m | 474 kg |
| Inside, steel and cables | 9 | 3.57 × 3.0 m | 66 kg |

- All 23 weigh 5.39 t: 1.62 t steel, 3.39 t layers and 0.39 t windows and entrance door. Doors and windows use 40 kg/m² until the supplier gives real weights. Cables and boxes are not included.
- The four side walls had to split. Each was about 4.2 m wide and 3.9 m tall, which no lorry position allows within 2.55 m width and 4.0 m height.
- Panels 3.0 m tall lean about 21° on a rack. The side panels travel on end. These positions assume a 1.1 m deck, so the haulier must confirm the vehicle and rack.

## What is fitted where

| Part | Workshop | Site |
| --- | --- | --- |
| Outside board, EPS and finish | Whole panel | Joint strips and corners, 29.8 m² over all layers |
| Windows and entrance door | All seven, sealed and locked shut | Garden door, because it is heavy and twists easily |
| Wool | 47.1 m² | 45.3 m² in the open strips |
| Plasterboard, outside walls | 52.4 m² | 52.9 m² in the open strips |
| Plasterboard, inside walls | None | Both sides, after the services are tested |
| Cables, conduit and boxes | In every panel | Pull the cables to the board and between devices |

### Open strips inside

| Strip | Size | Why |
| --- | ---: | --- |
| Bottom | 600 mm | A drill must stand over the raft anchors. Half a board closes it. |
| Beside each corner and joining wall | 300 mm | Reach the rivets |
| Above the ceiling | from 2800 mm | Roof fixings and cable entries. The ceiling hides the joint. |

## Three standard joints

**1. Wall to wall**
- Steel: 6 to 8 rivets through the two end studs, fixed from inside. The house has 34 at panel splits and 184 between walls.
- Outside: the boards meet at the joint and are taped. A 200 mm EPS strip fills the gap. A 400 mm strip of mesh and finish covers it and laps the panel insulation by 100 mm on each side.
- Corners: the front and back panels own the corner. Its board, insulation and finish go on after both walls are fixed.

**2. Wall to raft**
- Steel: 113 anchors through the bottom track, drilled from inside after the panel is plumb.
- Still to design: the levelling gap, its packers and grout, and the airtight seal under the track. The model sets the track directly on the raft.
- Survey the raft before the panels are finished. Agree the tolerance with the supplier.

**3. Wall to roof**
- The outside finish stops at the wall head. The airtight rim board and its insulation go on after the roof frame, as in the [roof order](HOUSING-M3-ROOF.md).
- The lattice roof has 80 modelled fixings to the walls. The [Z purlin roof](HOUSING-M3-Z-ROOF.md) still needs its connections designed. The wall panels suit either roof.

## Power and data

**No cable crosses a panel joint inside a wall.** The [electrical layout](HOUSING-M3-ELECTRICAL.md) is the same as in the house built on site.

- 42 of the 54 cables end in 21 panels: 35 for power and 7 for data. The other 12 feed ceiling lights and fans, the street and the roof.
- In the workshop, fit the boxes and conduits with a pull cord. Coil any cable that starts in the panel at the top.
- On site, 27 cables run unbroken to the board or cabinet, above the ceiling before it closes. The other 27 only reach the next device on their circuit.
- Sockets sit in the bottom strip, which stays open until the raft anchors are in. Close it, then fit the skirting and pull the socket cables through it.
- The board and telecom cabinet are both in the front left panel, so the workshop can wire and test that panel first.
- Label both ends with the panel and circuit. The [cable register](examples/housing-m3-cables.csv) gives each length without spare.

This replaces the five ceiling hatches and the plug connectors above the ceiling. One hatch stays, in the laundry, for the main runs and fan ducts. A licensed electrician must test and certify the finished installation.

## Water and drains

**The outside walls contain no water pipes.** Two frames made in the workshop stand in front of the back wall. Sheet M103 shows both, and the [frame register](examples/housing-m3-service-frames.csv) lists every member, fitting and joint.

| Frame | Size | Steel | Contains |
| --- | --- | ---: | --- |
| Bathroom | 1882 × 1450 mm, 150 mm deep | 23 kg | Hot and cold runs, both shower outlets and the WC feed |
| Laundry | 1382 × 1450 mm, 150 mm deep | 17 kg | Water inlet, heater and washer connections |

The posts and rails are C90 sections in one 41 mm layer on the room side. The pipes run behind them, so no pipe needs a hole in the frame.

| Site joint | Number |
| --- | ---: |
| Cold inlet | 1 |
| Between the two frames | 2 |
| Bathroom frame to the riser | 2 |
| Heater | 2 |
| WC and washer | 2 |
| Kitchen sink | 2 |

- **The pipes are close together.** Between the frame and the end stud of the wall they cross, there is 12 to 13 mm in front, between the pipes and behind. Pipe insulation thicker than 6 mm needs the stud moved.
- Use one unbroken pipe from the bathroom riser to the kitchen. Put no joint inside a closed wall.
- Test each frame in the workshop, then test the whole system before closing anything.
- The five drains rise from the raft in front of the frames, for the WC, shower, washer, basin and kitchen. Set their sleeves with a template and use an adjustable coupling for small errors.
- Feet, cleats, fixings and the shower mounting plate are for the supplier to design.

## With the Z purlin roof

[One file](examples/housing-t2-m3-workshop.hxon) combines both options. The panels, cables and frames stay the same, and no route clashes.

| House, budget figures | M3 | Panels only | Panels and Z roof |
| --- | ---: | ---: | ---: |
| Self-assembled frame | €133,012 | €133,383 | **€131,253** |
| Hired crew | €136,148 | €136,638 | **€130,743** |

[All cost lines](examples/housing-m3-workshop-costs.csv) are budget rates. They do not include the workshop, the water frames, the hatch, racks or lifting. The roof beams still need their connections and an engineer's check.

## The one-bedroom house

The [T1](examples/housing-t1-panels.hxon) uses the [same settings](examples/housing-panels.hxon): what the workshop fits, the open strips, the side wall joints and both water frames. Each house file adds only its own windows and the joint in its front wall.

| | T2 | T1 |
| --- | ---: | ---: |
| Panels | 23 | 19 |
| Heaviest | 797 kg | 474 kg |
| Extra cost, team assembles the frame | €370 | €290 |

The T1 front splits between the telecom cabinet and the living room window. In one piece it would weigh 847 kg and save about €37. The trial panel below is the same in both houses.

## The three-bedroom house

The [T3](examples/housing-t3-panels.hxon) uses the [same shared panel settings](examples/housing-panels.hxon) and splits its east gables (`b21` and `b5`) and front wall (`b1` between the telecom cabinet and living room air conditioner). All 29 panels fit an ordinary lorry; the heaviest is 534 kg (`b20`). Combined with the Z purlin roof in [housing-t3-workshop.hxon](examples/housing-t3-workshop.hxon), budget totals are €143,844 (team) or €143,665 (hired crew).

## Trial panel

Use **North 2 (`b6`)**, the back wall of bedroom 1. It is 3.68 × 3.0 m and weighs about 474 kg with its window, wool and board. It has one cable drop, for the bedroom heater. Build it with a 600 mm sample of the next panel, so that joint 1 is also tested.

1. Build the panel flat and square, fit the window, conduit, wool and board. Record both diagonals.
2. Lift it from the proposed points, load it, drive it and unload it.
3. Measure the diagonals again. Check the finish and plasterboard for cracks and the window for free movement.
4. Close the outside joint, spray it with water and look for leaks from inside.
5. Drill one anchor and fix one corner through the open strips. Pull and test the cable.
6. Record the hours for each step. Compare them with the same wall built on site.

| Result | Build the other panels with |
| --- | --- |
| Everything passes and saves hours | All layers |
| Board cracks or saves no time | Outside finish and windows, open inside |
| Finish or window fails | Steel, outside board and conduits only |

## Before ordering

1. The engineer or supplier must check lifting points, props, wind while standing, and the bracing lost at the new splits.
2. Confirm crane reach and firm ground at the plot for 800 kg plus lifting gear.
3. Fix every socket, pipe and window position before production.
4. Keep closed panels dry in transport and storage. Wet wool or board must be replaced.
5. Confirm with the finish supplier that a joint strip can be closed on site and stay invisible.
6. Ask the accountant how workshop assembly must be contracted for 6% VAT.

The steel audit has no errors. The service screen finds no clashes in 426 route segments.

## Reproduce

```sh
base="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-m3-panels.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
```

The package holds `wall-panels.csv` and `cables.csv`.
