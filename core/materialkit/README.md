# MaterialKit

MaterialKit owns Materia’s portable [material records](src/materialkit/MaterialDef.hx), [built-in catalog](src/materialkit/MaterialLibrary.hx) and [property conversions](src/materialkit/MaterialProperties.hx). It has no native dependencies or dependencies on other Materia kits.

```haxe
import materialkit.MaterialLibrary;
import materialkit.MaterialProperties;

final plywood = MaterialLibrary.require("plywood-birch");
final mass = MaterialProperties.massKg(plywood, 1.0 * 1200 * 600 * 18);
```

[MaterialRef](src/materialkit/MaterialRef.hx) combines a source with a stable ID. ArchKit writes explicit links such as `project:f7` and `catalog:plywood-birch`. Existing bare IDs still resolve against the project first and then the catalog. A qualified reference only searches its declared source. Consumers own their project materials and treat resolved definitions as read-only within a snapshot.

The physical record carries density in kg/m³. Volumes passed to `massKg` are in mm³. Visual base color is normalized sRGB. `MaterialProperties.basic` maps packed RGB and density to a dielectric material with roughness 0.65 and uses the supplied name as the specification. It leaves engineering data unspecified. Sheet, mechanical and router properties are optional. Consumers must check for the properties they need.

Consumers import `materialkit.MaterialDef` and `materialkit.MaterialLibrary` directly; ProjectKit derives scene finishes through `materia.project.Appearance.Appearances.forMaterial`. ArchKit owns HXON authoring and layer links. BIM layers use the same material records directly. Scene rendering and process-specific calculations stay with their respective kits.
