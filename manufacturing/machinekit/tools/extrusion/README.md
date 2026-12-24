# Supplier section verification

`extract_supplier_sections.py` reconstructs the constant-Z start face of the
pinned Motedis 20x20 and 20x40 slot-5 STEP models as native Haxe dimensions.
It retains each line and circular arc, normalizes the XY origin, and rotates the
20x40 section 90 degrees. Coordinates are rounded to 0.0000001 mm. Original
supplier models are downloaded only into the ignored build directory.

From the repository root:

```sh
python3 manufacturing/machinekit/tools/extrusion/extract_supplier_sections.py --download --check
./haxeon/scripts/haxeon run --project manufacturing/machinekit/tests/extrusion/supplier-verification.json
```

The manifest records exact product/CAD URLs, source hashes, the original file
names, normalization, checked date and measured area baselines. A changed source
fails verification rather than silently replacing library geometry. Omit
`--check` only when intentionally regenerating `SupplierSectionData.hx` after
reviewing a source change. This extraction supports only planar XY end faces
bounded by lines and circles, with one outer wire; unsupported geometry fails.

`SupplierCadVerification` imports the original STEP through OCCT independently
of the extractor, checks its SHA-256, centers and rotates the solid, and compares
volume and symmetric solid difference against the generated section at 1 ppm
relative tolerance. Its measured report is written to
`build/extrusion-supplier-research/verification.json`.

This verifies nominal section geometry. It does not verify alloy, density,
manufacturing tolerances, accessory specifications or physical load capacity.
Product CAD and source pages remain available from Motedis at the manifest URLs;
this repository contains the derived dimensional records, not their STEP files.

## Supplier hardware

`fetch_supplier_hardware.py --download` fetches the four archives pinned by
`supplier-hardware.json`, checks their SHA-256 digests, extracts the exact STEP
members, and verifies drawings when the supplier lists one. Cap entries have no
separate drawing in the catalog. Without `--download`, the command verifies the
cached sources. None of these CAD files is bundled with the library.

`SupplierHardwareVerification` independently imports the original solids, checks
bracket screw-window clearance, the nut pilot-bore axis and spring-ball contact,
actual longitudinal bounds, cap centering and both cap ends. It compares nominal
interference against the recorded measurements and writes
`build/extrusion-supplier-research/hardware-verification.json`. Source press-fit
and spring geometry is preserved without deformation. `SupplierHardwareEditorTests`
checks mounting, preview, identity, saved documents, undo/redo and UI confirmation.

```sh
python3 manufacturing/machinekit/tools/extrusion/fetch_supplier_hardware.py --download
./haxeon/scripts/haxeon run --project manufacturing/machinekit/tests/extrusion/hardware-verification.json
./haxeon/scripts/haxeon run --project app/tests/haxeon.toml -- --only SupplierHardwareEditorTests
```

The native checks require the usual pinned OCCT install. For an external shared
cache, configure `CADKIT_OCCT_DIR` or `MATERIA_CACHE_DIR` as for the application.
Verification covers nominal source geometry and mounting references, not physical
fit, spring preload, material, manufacturing tolerances or load capacity.
