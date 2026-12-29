# MaterialKit

MaterialKit owns Materia’s portable [material records](src/MaterialDef.hx), [built-in catalog](materials.hxon) and [property conversions](src/MaterialProperties.hx). It has no native dependencies or dependencies on other Materia kits; it reads HXON through `haxeon-schema`.

```haxe
import materia.material.MaterialLibrary;
import materia.material.MaterialProperties;

final plywood = MaterialLibrary.require("plywood-birch");
final mass = MaterialProperties.massKg(plywood, 1.0 * 1200 * 600 * 18);
```

## Catalogs

[materials.hxon](materials.hxon) holds every built-in material. [MaterialLibrary](src/MaterialLibrary.hx) embeds it with `Embed.hxon`, so a mistake in it is a compile error and nothing is parsed at run time. Each lookup returns a new record that its caller may change.

A project can supply its own `materials.hxon` of the same shape, without recompiling:

```hxon
materials {
  material "al-5052-h32" {
    name = "5052-H32, supplier lot"
    spec = "EN AW-5052 H32"
    density = 2680kg/m3
    baseColor = [0.88, 0.89, 0.9]
    metallic = 1
    roughness = 0.38
  }
}
```

```haxe
final custom = try MaterialLibrary.parseOverlay(source);
final materials = MaterialLibrary.merge(MaterialLibrary.all(), custom);
final material = MaterialLibrary.requireIn("al-5052-h32", materials);
```

A material with a built-in ID replaces that one completely, so copy the fields to keep. `aliases` are only for the built-in catalog. `get`, `require` and `resolve` search the built-in catalog alone. [material.schema.hxon](material.schema.hxon) is the contract, exported from [MaterialCatalog](src/MaterialCatalog.hx); a test keeps the two equal.

## Records

[MaterialRef](src/MaterialRef.hx) combines a source with a stable ID. ArchKit writes explicit links such as `project:f7` and `catalog:plywood-birch`. Existing bare IDs still resolve against the project first and then the catalog. A qualified reference only searches its declared source. Consumers own their project materials and treat resolved definitions as read-only within a snapshot.

The physical record carries density in kg/m³. Volumes passed to `massKg` are in mm³. Visual base color is normalized sRGB. `MaterialProperties.basic` maps packed RGB and density to a dielectric material with roughness 0.65 and uses the supplied name as the specification. It leaves engineering data unspecified. Mechanical properties are optional. Consumers must check for the properties they need.

Process data is not part of a material. Each domain keeps its own table keyed by material ID: sheet development defaults in [SheetMaterialCatalog](../../cad/sheetmetal/src/SheetMaterialCatalog.hx), specific cutting force in [MachiningMaterialCatalog](../../manufacturing/cam/src/MachiningMaterialCatalog.hx) and router chip loads in [RouterMaterialCatalog](../../manufacturing/toolpath/src/router/RouterMaterialCatalog.hx). They cover built-in materials only.

Consumers import `materia.material.MaterialDef` and `materia.material.MaterialLibrary` directly; ProjectKit derives scene finishes through `materia.project.Appearance.Appearances.forMaterial`. ArchKit owns HXON authoring and layer links. BIM layers use the same material records directly. Scene rendering and process-specific calculations stay with their respective kits.
