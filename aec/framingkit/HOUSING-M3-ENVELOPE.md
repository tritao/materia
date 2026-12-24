# Casa Pátio · M3 envelope review

See [M3-C01](HOUSING-M3-INSTALLATION.md) for the installation parts added to the B01 openings.

## M3-B01 · revised coordination model

[Illustrated B01 review](examples/housing-m3-b01.html) · [Editable M3](examples/housing-t2-m3.hxon) · [Corner checks](examples/housing-m3-b01-corners.csv) · [Frame to lining](examples/housing-m3-b01-openings.csv) · [IFC voids](examples/housing-m3-b01-voids.csv) · [Terrace](examples/housing-m3-b01-deck.csv) · [Quantities and pricing](examples/housing-m3-b01-costs.csv)

**Hold fabrication.** The 10 mm joint and 76 mm deck offset are editable trial values. The supplier, building designer and engineer still need to confirm installation tolerances, shims and bearing, threshold waterproofing, access, insulation and drainage.

| Item | M3-A01 | M3-B01 |
|---|---:|---:|
| Terrace base intersection with raft | 0.011016 m³ | 0 m³ |
| Exterior fitting gap after sill or threshold | 0 mm | 10 mm |
| Steel | 2673.898 kg | 2674.032 kg |
| Members / machining operations | 817 / 5780 | 817 / 5780 |
| Exterior board including returns | 117.564 m² | 118.100 m² |
| EPS | 112.872 m² | 113.610 m² |
| Lining | 224.393 m² | 221.022 m² |
| Owner-assembled house allowance | €124,652.48 | €124,588.37 |

The €64.11 decrease reflects changed quantities at the existing study rates. No new allowance covers the terrace transition, supplier-specific seals or thermal detailing. Earlier option costs and drawings are dated snapshots. Re-run both sides of any new comparison with the same code.

- Room corners turn each layer at its own outer edge. The lining stops at the perpendicular core. The IFC check compares board, EPS and render against the M3 wall dimensions in a 600 × 600 mm crop at each corner at Z +775.25. It measures plan coverage only. Retain inspection of roof transitions and the plinth.
- The terrace retains its 3600 × 2400 footprint. Its inner edge is Y −250.5, 50.5 mm beyond the raft. The 76 mm space to the façade needs a supported drained transition. No transition product is modeled. The 40 mm level change still needs access review.
- The seven exterior products retain nominal dimensions. Each installationGap increases the lined width by twice the allowance, raises the head and lowers the cut below the sill or threshold. The 12 mm liner is additional to that allowance when sizing the steel opening. The placement field defaults to zero and targets steel walls without separate lintels. Change it per opening after supplier review. The IFC and lining checks report residual space after deducting the scheduled sill or threshold.

### Service coordination

The original bathroom extract at X 4000 intersected a b7 stud after the new cuts. Run ae19 and access box M3-D1 move 100 mm east together to X 4100. Length remains 1180 mm. The new screen reports 143 segments, zero potential clashes and 49 locations requiring review. Confirm product collars, installation clearance and weather sealing. The connection audit matches 1874 fasteners across 817 members.

## M3-A01 · archived findings and proposals

The following sheets show the previous geometry and trial solution. Use the B01 model and tables above for current quantities. The earlier thermal, weather and moisture decisions remain open.

[Six annotated sheets](examples/housing-m3-envelope.html) · [Open actions](examples/housing-m3-envelope-actions.csv) · [Opening checks](examples/housing-m3-envelope-openings.csv) · [Terrace check](examples/housing-m3-envelope-deck.csv)

This study uses the [editable M3 house](examples/housing-t2-m3.hxon) and [foundation review](HOUSING-M3-FOUNDATION.md). Hold fabrication pending design review. The sketches leave M3 and its estimate unchanged.

### Original issues

1. Reconcile the southwest corner across the framing components and IFC. At Z 775.25 the b1 EPS corner face stops at Y −88.5 and b3 field EPS starts at +89. The separate b1 wrap-return/start/cb3 occupies X −254.5 to −174.5 outside the finished west plane. Check core and lining extents before changing WallSheathing.cornerPieces. Verify all corner orientations and regenerate quantities.
2. Resolve f2 against the 200 mm raft projection. The base occupies 25.5 × 120 × 3600 mm of the raft. E03 tests moving the whole terrace outward by 75.5 mm. The assumed separation requires a supported and drained transition and a site check. Preserve the current outside limit by studying a shorter terrace if required.
3. Obtain supplier installation joints before resizing openings. All seven exterior frames have zero residual space to the modeled returns. Compare approved rough sizes to the steel and regenerate framing, schedules and IFC together.

E04–E06 record unresolved thermal, air, weather, moisture and supplier decisions. No junction heat-flow, condensation, structural, access or drainage capacity calculation is included. Check the site, products and performance requirements with the responsible designers.

## Reproduce the measurements

From the repository root follow [M3 regeneration](HOUSING-M3.md#regenerate) for matching frame.ifc and openings.csv. Use Python with IfcOpenShell, NumPy and Shapely 2. Run

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
python3 aec/archkit/ifc/tools/m3_envelope.py "$out/frame.ifc" "$out/openings.csv" "$out/envelope"
"$hx" run --project aec/framingkit/examples -- --deck-raft "$house" > "$out/envelope/deck.csv"
python3 -m unittest discover -s aec/archkit/ifc/tools
"$hx" test --project framingkit
```

The Python tool slices selected IFC4 bodies in metres at fixed M3 stations and writes nine SVGs in mm and corner, lining and void checks. It matches exterior frame sides by location and dimensions. Gaps are measured along increasing world X or Y and vertically, subtracting scheduled sill and threshold depths at the base. Negative values indicate overlap. Reveal depth comes from the schedule. These checks assume the M3 naming scheme, axes and a matching export.

The terrace overlay uses HXON floor courses because this IFC lacks a terrace body. The separate command sums intersections with the rectangular raft parts and ignores face contact. The sheets and review notes are annotated snapshots. Reconcile them manually after any revision.
