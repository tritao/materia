# Casa Pátio · Walls made in the workshop

[Variant file](examples/housing-t2-m3-panels.hxon) · [Panel register](examples/housing-m3-wall-panels.csv) · [M3 house](examples/housing-t2-m3.hxon) · [Steel quote request](PATAIAS-RFQ.md)

**The walls become 23 panels that all fit an ordinary lorry. The heaviest is 540 kg before its door and window.** The house looks the same and the rooms do not change. The extra steel costs about €375 if the team assembles the frame, or €495 with a hired crew. Workshop space, transport racks and lifting are not priced. An engineer has not checked it.

## The panels

| Walls | Panels | Largest | Heaviest |
| --- | ---: | --- | ---: |
| Front | 2 | 6.08 × 3.0 m | 540 kg |
| Two sides | 8 | 2.7 × 3.87 m | 289 kg |
| Back | 4 | 3.68 × 3.0 m | 341 kg |
| Inside, steel only | 9 | 3.57 × 3.0 m | 66 kg |

- The front splits at 6.0 m, between the living room window and the garden door.
- The four side walls had to split. Each was about 4.2 m wide and 3.9 m tall, which no lorry position allows within 2.55 m width and 4.0 m height.
- Panels 3.0 m tall lean about 21° on a rack. The side panels travel on end. These positions assume a 1.1 m deck, so the haulier must confirm the vehicle and rack.
- All 23 weigh 4.25 t together, of which 1.62 t is steel.

## What is fitted where

| Workshop | Site |
| --- | --- |
| Steel frame | Joint strips and corner returns |
| Outside board and opening returns | Cavity wool and room board |
| EPS insulation, mesh and outside finish | Pipes, cables and sockets |
| Window, on the trial panel first | Final coat across the joints, if the finish needs one |

The inside stays open on purpose. The crew needs it to reach the anchors, the panel fixings and the services.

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

## Trial panel

Use **North 2 (`b6`)**, the back wall of bedroom 1. It is 3.68 × 3.0 m, weighs 341 kg and has one window. It uses every workshop layer and meets a neighbour in line and at a corner. Build it with a 600 mm sample of the next panel, so that joint 1 is also tested.

1. Build the panel flat and square, then fit the window. Record both diagonals.
2. Lift it from the proposed points, load it, drive it and unload it.
3. Measure the diagonals again. Check the finish for cracks and the window for free movement.
4. Close the joint with the sample panel, spray it with water and look for leaks from inside.
5. Record the hours for each step. Compare them with the same wall built on site.

Finish the other panels in the workshop only if this one passes. Otherwise deliver them with steel and outside board, and apply the insulation and finish on site.

## Before ordering

1. The engineer or supplier must check lifting points, props, wind while standing, and the bracing lost at the new splits.
2. Add the real door and window weights. They are not in the panel weights.
3. Confirm crane reach and firm ground at the plot.
4. Fix every socket, pipe and window position before production.
5. Confirm with the finish supplier that a joint strip can be closed on site and stay invisible.
6. Ask the accountant how workshop assembly must be contracted for 6% VAT.

The steel audit has no errors. The service screen finds no clashes in 204 route segments.

## Reproduce

```sh
base="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
house="$PWD/aec/framingkit/examples/housing-t2-m3-panels.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --shop-panels "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$base" "$house"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --package "$house" "$(mktemp -d)"
```
