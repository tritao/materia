# Casa Pátio · Walls made in the workshop

[Variant file](examples/housing-t2-m3-panels.hxon) · [Panel register](examples/housing-m3-wall-panels.csv) · [Plug register](examples/housing-m3-panel-plugs.csv) · [Steel request](PATAIAS-RFQ.md) · [Services request](PATAIAS-SERVICOS.md) · [With the Z purlin roof](examples/housing-t2-m3-workshop.hxon)

**The walls can arrive as 23 panels with insulation, finish, windows, wool, part of the plasterboard and cables. They all fit an ordinary lorry, and the heaviest is about 805 kg.** The rooms do not change. The extra steel costs about €375 if the team assembles the frame, or €495 with a hired crew. Workshop space, connectors, racks and lifting are not priced. An engineer has not checked it.

**Build one trial panel before committing to the plasterboard.** Even with everything fitted, 53 of the 107 m² of board inside the outside walls must wait for the site, because the crew needs to reach the fixings.

## The panels

| Walls | Panels | Largest | Heaviest |
| --- | ---: | --- | ---: |
| Front | 2 | 6.08 × 3.0 m | 805 kg |
| Two sides | 8 | 2.7 × 3.87 m | 393 kg |
| Back | 4 | 3.68 × 3.0 m | 474 kg |
| Inside, steel and cables | 9 | 3.57 × 3.0 m | 66 kg |

- All 23 weigh 5.39 t: 1.62 t steel, 3.44 t layers and 0.32 t windows and entrance door. Doors and windows use 40 kg/m² until the supplier gives real weights. Cables and boxes are not included.
- The four side walls had to split. Each was about 4.2 m wide and 3.9 m tall, which no lorry position allows within 2.55 m width and 4.0 m height.
- Panels 3.0 m tall lean about 21° on a rack. The side panels travel on end. These positions assume a 1.1 m deck, so the haulier must confirm the vehicle and rack.

## What is fitted where

| Part | Workshop | Site |
| --- | --- | --- |
| Outside board, EPS and finish | Whole panel | Joint strips and corners, 29.8 m² over all layers |
| Windows and entrance door | All six, sealed and locked shut | Garden door, because it is heavy and twists easily |
| Wool | 48.9 m² | 45.3 m² in the open strips |
| Plasterboard, outside walls | 54.1 m² | 52.9 m² in the open strips |
| Plasterboard, inside walls | None | Both sides, after the services are tested |
| Cables, conduit and boxes | In every panel | Run the tails to the hatches and plug in |

### Open strips inside

| Strip | Size | Why |
| --- | ---: | --- |
| Bottom | 600 mm | A drill must stand over the raft anchors. Half a board closes it. |
| Beside each corner and joining wall | 300 mm | Reach the rivets |
| Above the ceiling | from 2800 mm | Roof fixings and plugs. The ceiling hides the joint. |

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

**Every device on a wall already has a straight drop from above the ceiling, so no cable crosses a panel joint inside a wall.**

- 37 drops sit in 21 panels: 34 for power and 3 for data. Another 10 feed ceiling lights and fans.
- Each cable leaves the top of its wall with a coiled tail. The tail runs unbroken to the nearest hatch and plugs into the main run there.
- The board and telecom cabinet are both in the front left panel.
- Low sockets sit in the bottom strip. Fix their boxes to the steel in the workshop, then cut the strip around them.
- Label both ends with the panel and circuit. Leave spare cable, since the register lists only the route length.

### Ceiling hatches

Five hatches of 600 × 600 mm reach every connection. Sheet E101 shows them. Together the tails measure 108 m, and the longest is 5.8 m.

| Hatch | Room | Cables |
| --- | --- | ---: |
| H1 | Kitchen | 14 |
| H2 | Living room | 9 |
| H3 | Hall | 5 |
| H4 | Bathroom | 8 |
| H5 | Laundry | 11 |

The bedrooms have none. The clash screen keeps 200 mm clear above each hatch. The main runs pass just above that. Fit each hatch with the ceiling's own board. The one in the bathroom must suit damp rooms.

A licensed electrician must accept the plug system, its current rating and its access, then test and certify the finished installation. Junction boxes at the same hatches are the simpler alternative. The services request asks for both prices.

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

[One file](examples/housing-t2-m3-workshop.hxon) combines both options. The panels, plugs and frames stay the same, and no route clashes.

| House, budget figures | M3 | Panels only | Panels and Z roof |
| --- | ---: | ---: | ---: |
| Self-assembled frame | €128,723 | €129,099 | **€126,970** |
| Hired crew | €131,834 | €132,328 | **€126,435** |

[All cost lines](examples/housing-m3-workshop-costs.csv) are budget rates. They do not include the workshop, the water frames, connectors, hatches, racks or lifting. The roof beams still need their connections and an engineer's check.

## Trial panel

Use **North 2 (`b6`)**, the back wall of bedroom 1. It is 3.68 × 3.0 m and weighs about 474 kg with its window, wool and board. It has one cable drop, for the bedroom heater. Build it with a 600 mm sample of the next panel, so that joint 1 is also tested.

1. Build the panel flat and square, fit the window, conduit, wool and board. Record both diagonals.
2. Lift it from the proposed points, load it, drive it and unload it.
3. Measure the diagonals again. Check the finish and plasterboard for cracks and the window for free movement.
4. Close the outside joint, spray it with water and look for leaks from inside.
5. Drill one anchor and fix one corner through the open strips. Plug in and test the cable.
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

The steel audit has no errors. The service screen finds no clashes in 204 route segments.

## Reproduce

```sh
base="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-m3-panels.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
```

The package holds `wall-panels.csv` and `panel-plugs.csv`.
