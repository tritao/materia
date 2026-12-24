# Casa Pátio · M3-C01 window and door installation

C01 is archived. The [D01 exterior floor study](HOUSING-M3-OUTDOORS.md) updates the editable house and adds a membrane at both doors.

[Generate the interactive sections](#reproduce-the-review) · [Editable house](examples/housing-t2-m3.hxon) · [Part register](examples/housing-m3-c01-parts.csv) · [IFC checks](examples/housing-m3-c01-check.csv)

**For coordination only.** C01 adds trial components to the seven exterior openings in [B01](HOUSING-M3-ENVELOPE.md). All profiles, spacing and materials are study assumptions. The four internal doors retain their original details. No supplier, fastener or load capacity has been selected.

## Read the model

The assembly is generated from each placed door or window. A positive `bracketPitch` in mm opts the opening into the trial system and sets the maximum distance between bracket centres. Zero disables the installation parts. The separate `installationGap` controls the lined aperture. Both fields default to zero. Changing pitch alone leaves the steel opening, joinery and void dimensions unchanged.

In the frame IFC, expand the window or door and look for part tags such as `b1/installation/d3/bracket/start/0`. The same tags identify the parts in the CSV. Vertical sweeps start at a height above the storey datum. Horizontal sweeps start along the trimmed wall from its low-coordinate end. The interactive sections put the outdoors below the plan and to the left of the sections. The section through the end dam is 0.5 mm inside the product edge.

| Item | M3-C01 geometry | Before release |
|---|---|---|
| Jamb clips | 44 folded Z profiles, 2 mm thick, 40 mm high. Nominal 600 mm maximum pitch. First and last centres 150 mm from frame ends. | Select steel and corrosion protection, verify frame attachment and fastener paths through the 12 mm liner to jamb steel, confirm loads, edge distances and access. |
| Insulated reveals | 21 returns covering 27.704 m of jambs and heads. The 10 mm return runs from the finish to the front of the frame. | Check product compatibility, frame overlap, sash clearance, heat loss and local surface temperatures. |
| Seal strips | 21 exterior and 21 interior pieces. Each line is 27.704 m before laps or waste. Modeled joint cross section 10 × 4 mm. | Agree substrate, corner laps, sill transitions, backer, movement and the interface with the wall air and weather layers. |
| Base supports | Five window strips totalling 5.4 m and two door strips totalling 2.7 m. The 153 × 10 mm section occupies the gap over the lined core. | Verify compression, deflection, blocking, fixing, creep, thresholds and front edge bearing. The wide slider requires a separate load check. |
| Drainage | Seven secondary trays, 8.1 m in total, with 14 triangular end closures. The top drops 5 mm from the core to the lip. The drip extends 18 mm below the product underside. | Review front discharge, rear waterproofing, upstands, exposed sill slope, frame weeps, seal continuity and a water test. The original sill remains flat. |

For D02, the trial drip ends 25 mm beyond the façade. The 76 mm terrace separation still needs an independently supported, drained access transition. Neither the drip nor the threshold strip bridges that space.

## Quantities and exclusions

The installation register is a separate enquiry list. The B01 owner-assembly allowance of €124,588.37 remains unchanged. No new amounts have been assigned to these parts. Reconcile PT18 and the joinery quote before adding costs. No holes, screws, supplier machining or drilling instructions are generated. The parts are available through the framing generator, register and IFC decomposition. They do not have individual desktop editor handles.

## Reproduce the review

Use the [M3 export workflow](HOUSING-M3.md#regenerate) with the current editable house, a fresh output directory and matching frame.ifc and openings.csv files. The older base checkout needs the documented compiler compatibility guards. From the Materia root run

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
"$hx" run --project aec/framingkit/examples -- --installation "$house" > "$out/parts.csv"
python3 aec/archkit/ifc/tools/m3_installation.py "$out" "$out/installation"
python3 aec/archkit/ifc/tools/m3_envelope.py "$out/frame.ifc" "$out/openings.csv" "$out/envelope"
python3 -m unittest discover -s aec/archkit/ifc/tools
"$hx" test --project aec/framingkit
"$hx" test --project aec/archkit
```

The Python checks use IfcOpenShell, NumPy and Shapely 2. They reconcile identifiers, roles, lengths and volumes, check bracket contact with the nominal frame side, compare base extents to the frame, and test outward drip orientation. The overlap screen compares bounds against exported wall parts, steel members, windows, doors and roof geometry. It checks the tray and dam contact in section and the tray profile against projected board bounds. The viewer check verifies each part has a window or door parent and a nonempty body with host opening subtraction enabled. The screen does not assess fastener access, complete waterproofing, structural or thermal performance. Service coordination and tee or corner reviews remain separate.
