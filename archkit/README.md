# ArchKit

ArchKit is a headless, experimental Haxeon package for resolving HXD buildings into storeys, orthogonal spaces, boundaries, layered walls, hosted openings and slab panels. No graphics device, CAD kernel or Materia application process is needed.

[Language reference](LANGUAGE.md) · [Semantic model](ARCHITECTURE.md) · [Building schema](schemas/building.schema.hxd) · [Riverside source](examples/house.hxd) · [TODOs](TODO.md)

![Riverside, two 80 m² storeys with boundaries and space areas](examples/house.svg)

The [wall enclosure](examples/enclosure.hxd) shows six independent walls with a door and two windows. The [garden studio](examples/studio.hxd) shows an [L-shaped room](examples/studio.svg) with an expression-driven reading nook.

Open the [Materia HXD editor](../app/ARCHKIT.md) to select these elements in 3D and edit source or properties.

## Local development

Use Materia's pinned compiler for ArchKit, the BIM adapter and the editor. The [HXD source snapshot](../hxd/README.md) supplies the three experimental packages until the SDK includes them.

From the Materia root, run the embedded example, generate the SVG and run the test suites.

```sh
cd archkit
hx="$(cd ../haxeon && pwd)/scripts/haxeon"
(cd examples && "$hx" run)
(cd examples && "$hx" run -- house.hxd house.svg)
"$hx" test -W error
"$hx" test --target wasm32 -W error
```

The example accepts a path to any building HXD file, optionally followed by an SVG output path. Paths in the commands above are relative to the examples directory. The SVG uses wall thicknesses, door arcs, dashed thresholds and blue windows. Levels without walls show boundary lines. A named SVG file is replaced after successful resolution. Invalid input returns a nonzero exit status.

The embedded example resolves 13 spaces on two levels and measures 160 m². Its second pass changes the living room width from 6000 to 6500 mm. The ground-floor kitchen shifts east, two circulation spaces widen, and the upper bedroom extends to match the new eastern boundary. The total becomes 168 m².

## Using the package

```haxe
import archkit.Plan;
import archkit.Preview;

final plan = Plan.load(source).unwrap();
final building = plan.building;
final candidate = plan.setLength("a1", "width", 6500).unwrap();
final svg = Preview.svg(candidate);
```

Handle the Result error branch for user input. Use [Authoring](src/Authoring.hx) for templates, room creation, partitioning, merging, hosted openings, storeys and removal. For lower-level structural changes, pass a successful `plan.binding.restructure(...)` result to `Plan.resolve` before publishing a new plan. See [the tests](tests/src/PlanTests.hx) for failure handling and perimeter checks. IDs in the API omit the source marker `#`.

## Integration status

The Materia workspace includes the ArchKit suite and the CadKit-tagged native suite. The [IFC command](ifc/src/Main.hx) exports the native building model and decomposes [catalog LGS walls](../framingkit/README.md#ifc-export) into IFC parts. The optional [native adapter](../bimkit/geometry) supports live BIM updates, undo, redo and IFC4 export. Stair geometry remains future work.
