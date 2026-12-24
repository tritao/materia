# Casa Pátio T2 · M3 services review

[Compare the plans and enter quotes](examples/housing-m3-review.html) · [Editable M3](examples/housing-t2-m3.hxon) · [Zone dimensions](examples/housing-m3-zones.csv) · [M2 audit](HOUSING-BUILDABILITY.md)

**Use M3 for the next services review. Keep M2 as the price baseline.** The working design moves the water pipes out of fixture footprints and provides space for the exposed extract runs. The [17 decisions in the M2 tracker](examples/housing-release-review.csv) remain open until the responsible reviewers accept the design. This iteration deals with M2-02 through M2-04.

## What moved

- **Bathroom.** Move the 1000 × 900 mm shower 100 mm east and 150 mm south. Pull the basin 100 mm east. This gives a 150 mm rear zone and a 100 mm west strip. The mixer centres are X 4184 hot and 4334 cold at Y 8161 and Z 1250 mm. The assumed 150 mm spacing and height of 1100 mm above finished floor are for coordination. Check against the chosen valve, backing, waterproofing and shower head. The tray and WC planning rectangles now have **31 mm** between them. Check the actual pan, glass, seal and cleaning access. The 156 mm gap between basin and shower also needs a finish detail.
- **Laundry.** Move the appliance footprints 30 mm south, retaining the waste and electrical points. The resulting 161 mm rear strip carries the heater and washer feeds. Check valve access and actual equipment connectors. The WC feed ends at the rear edge of its footprint.
- **Water distribution.** Cold and hot mains cross b19 at Y 8211 and 8259 mm at different elevations. The scheduled 20 mm envelopes have only 11.5 mm nominal space to the adjacent stud boxes on their tight sides. Resolve insulation, fitting size and support before freezing the detail. Keep the existing kitchen connection through the loft. Drop the risers beside the sink unit in a 160 × 160 mm reservation and run short branches into the unit. The west basin strip has 9 mm from the cold envelope to the fixture edge. Confirm the lining and pipe build-up. Endpoints represent service connections, without proprietary fittings.
- **Power.** Replace the 30 and 50 mm links at ec194 and ec199 with direct feeds to ec156 and ec175. The two approaches are slightly angled. All 34 device positions and ten circuit assignments are retained. The shortest electrical segment is now 100 mm. Confirm box entries, access, capacity and protection.
- **Extract.** Raise the two 100 mm ducts by 60 mm and the 125 mm cooker run by 80 mm. All horizontal axes are at Z 2680 mm. Propose removable 240 × 240 mm enclosures with their undersides at Z 2560 mm, 2410 mm above the finished floor. Their gross lengths to the inside wall faces are 781, 711 and 1620 mm including 120 mm beyond each pickup centre. The cooker duct leaves 57.5 mm each side before lining, insulation, support and fittings. Price access panels, grille and hood interfaces, transitions and terminal protection. Confirm airflow, cleaning, noise and moisture control.

The orange boxes in the offline comparison and the seven IFC `PROVISIONFORSPACE` objects are design reservations. Their dimensions are controlled by the companion CSV in world mm. The four water volumes start at Z 230 mm above the raft, at the top of the skirting. Detail skirting interruptions and the waterproof junction at floor level separately. The three ducts still appear as below-ceiling items in the audit. Keep that warning until the enclosure design is accepted. No boards, fasteners, insulation, valves or labour are added by the reservation objects.

The [M3-B01 envelope revision](HOUSING-M3-ENVELOPE.md) supersedes the earlier steel cuts, terrace location and prices below. The wet core study remains archived as M3-A01.

## Verification · M3-A01

The [audit rows](examples/housing-m3-buildability.csv) retain handling, stock, waste, raft and duct checks. The [cost comparison](examples/housing-m3-costs.csv) includes the complete measures and catalogue.

| Check | M2 | M3 |
|---|---:|---:|
| Service segments | 141 | 143 |
| Vertical water runs inside fixture footprints | 9 | 0 |
| Non-joining segment pairs with ≤25 mm nominal gap | 3 | 0 |
| Smallest nominal gap between non-joining routes | 5 mm | 28 mm |
| Potential service clashes or steel contacts | 0 | 0 |
| Penetration review rows / locations | 54 / 49 | 54 / 49 |

The M3 frame was exported from the revised HXON. The 817 members, 1,874 fasteners, machining schedule, opening schedule, waste coordinates and device list reconcile with M2. A fresh IFC read verified 143 service solids, all device positions and circuit assignments and the bounds of seven reservation volumes. The expanded 10 mm non-host screen found no additional contacts. These screens use nominal envelopes, without fitting bodies or required installation tolerances.

Use the M3 penetration register with revision prefix `4cbe6b0921ab` for this export. The register identifies the frame and route bytes. Keep the companion zone CSV together with the IFC because the register hash does not include that CSV. The archived M2 manual is reference material only.

## Cost comparison

| Catalogue measure | M2 | M3 | Change in estimated cost |
|---|---:|---:|---:|
| PT51 water supply | 28.903 m | 29.674 m | +€26.99 |
| PT52 waste | 12.731 m | 12.731 m | €0.00 |
| PT53 containment | 114.520 m | 114.442 m | −€1.55 |
| PT54 extract | 4.739 m | 4.819 m | +€4.00 |
| Services package | €18,031.61 | €18,061.05 | +€29.44 |
| Owner-assembled house | €124,623.04 | €124,652.48 | +€29.44 |

The €29.44 covers the measured runs. The [comparison](examples/housing-m3-review.html) also accepts an installed enclosure rate over 3.112 m, a lump sum for pipe spaces and a net allowance for remaining changes. Include only incremental costs. Blank entries keep the revised total pending. The 84.823 m² model area excludes any effect of future enclosure finishes. No stock-loss correction or site premium has been applied.

## Regenerate

Use the [audit workflow](HOUSING-BUILDABILITY.md#repeat-the-screen) in a fresh directory, substituting `housing-t2-m3.hxon` and `M3-A01`. Use the following commands in place of its final coordination and IFC verification commands. Run from the Materia root. A checkout based on 08d700486 requires the upstream compiler compatibility fixes described in that workflow.

```sh
zones=aec/framingkit/examples/housing-m3-zones.csv
"$hx" run --project aec/framingkit/examples -- --costs "$PWD/aec/framingkit/examples/housing-t2-m2.hxon" "$house" > "$out/comparison.csv"
python3 aec/archkit/ifc/tools/coordinate_services.py "$out/frame.ifc" "$out/services.csv" "$out/coordination" --electrical "$out/electrical.csv" --zones "$zones"
python3 aec/archkit/ifc/tests/fixtures/verify_housing_services.py "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/electrical.csv" "$zones"
```

The optional zone check compares actual contacted run IDs with the declaration on each row and checks volumes against the coordination boxes and one another. It allows face contact. It cannot verify fitting clearance or detect every change within a zone. Review zone extents after edits. The offline comparison is a snapshot of this issue.
