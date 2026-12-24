# Casa Pátio · M3 foundation and wet core

[Four detail sheets](examples/housing-m3-foundation.html) · [Sleeve register](examples/housing-m3-sleeves.csv) · [Drainage falls](examples/housing-m3-falls.csv) · [North edge](examples/housing-m3-north-edge.csv)

**Hold the pour and all openings for design review.** The [F01 raft edge](HOUSING-M3-EDGE.md) moves the outer face to 90 mm from the wall axis and adds edge insulation. The detail sheets show the earlier 200 mm projection. The registers match F01.

This is a coordination issue derived from [M3](HOUSING-M3.md). It preserves the steel, fixture locations and service paths. The five red IFC reservations are tagged P08–P12 and have type `PROVISIONFORVOID`. They represent review volumes inside the existing slab. The model contains no new boolean cuts or approved sleeve products.

## Decisions for the next issue

| Review | Current geometry | Evidence to close |
|---|---|---|
| F01 · Drainage and structural | Four Ø50 routes and one Ø110 route pass through the 180 mm mat. A trial 25 mm radial allowance gives Ø100 and Ø160 envelopes. P09 has 110 mm to the edge band. | Select actual sleeve, seal, material and movement allowance. Compare full outside dimensions and tolerance against reinforcement, approved anchor locations and edge details. Return the marked register with the survey datum and reviewer. |
| F02 · Underground connections | ad148 combines kitchen and basin, ad146 adds the shower, and ad141 combines that branch with washer and WC. A nominal Ø110 envelope has 109.34 mm vertical space below the downstand at its inner face. | Replace shared nodes with real fittings. Verify inverts, rodding and venting, bedding and excavation support. Coordinate the remaining route from ad142 with a surveyed connection. |
| F03 · Wet-room installer | P11 remains X 4230, Y 7725. Finished floor Z 150 includes 55 mm screed. The model allocates no separate trap recess, wet-side membrane or local falls. | Select the drain, outlet direction and tray or formed fall. Provide a section to the connection below, including accessible trap, wall returns, mixer seals, movement joints, transition at the door and product-specific testing. Resolve the ground membrane collar separately from the upper waterproofing. |
| F04 · Envelope and structure | J680 at X 4387.5, Y 8400 passes through K21-2 below W04. The room face is 89 mm inboard of the wall datum. | Confirm base isolation and compatibility with the actual fastener, track bearing and tolerances. Detail continuity of damp and air control layers, plinth insulation, drainage and ground level. Coordinate the W1 rear pipe space with backing and skirting. |

**Before covering the work**, record the as-built sleeve positions and outlet levels, photographs of the coordinated reinforcement and services, product references and inspection or test results. Reconcile deviations with the project designers. Keep tracker items M2-06, M2-07, M2-13 and M2-15 open until the corresponding evidence exists.

## Regeneration and checks

Use the [M3 export workflow](HOUSING-M3.md#regenerate). The first directory contains frame.ifc, services.csv and house-fixings.csv. The coordination directory contains housing-services.ifc and housing-review.csv for that revision. From the Materia root run

```sh
python3 aec/archkit/ifc/tools/m3_foundation.py "$out" "$out/coordination" "$out/foundation"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --base-detail b7 "$PWD/aec/framingkit/examples/housing-t2-m3.hxon" > "$out/foundation/b7.svg"
python3 -m unittest discover -s aec/archkit/ifc/tools
```

The Python command writes the review IFC and three schedules. Use a fresh output directory for each option. The optional `--extra` is a radial sensitivity input in mm. It does not specify sleeve thickness or approval criteria. The sheets are a snapshot of the default M3 issue. Reconcile them manually after changes.

The tool checks the register revision, rectangular raft vertices, anchor placement against the fixing register, and waste cylinder positions and diameters against the service schedule. It compares trial circles to each other, nominal anchor bores and the inner edge of the downstand. The north crossing calculation uses the height of the sloping cylinder at the inner face. Pipe walls, sockets, construction gaps, reinforcement, ground, actual equipment and loads are outside this calculation. No allowance has been added to the M3 budget.
