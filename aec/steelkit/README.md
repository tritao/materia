# SteelKit

Use `ChannelCatalog.freecad` for the seven metric sections from LightSteelFraming.
Each catalog has its own profile keys. To model supplier stock, create a
`ChannelCatalog` with your own `Channel` values and optional `SteelGrade`,
manufacturer and product identifiers. FramingKit currently exposes the bundled
catalog in its inspector.

`Channel` takes outside web, flange, lip and thickness in mm. A zero lip gives
a U section. `properties()` sums non-overlapping rectangles with sharp corners.
The x axis points from the outside of the web toward the flange tips. The y axis
runs along the web. Results are gross area (mm²), centroid distance from the
outside web face (mm), and second moments about the centroidal axes (mm⁴).

For a length in mm, `stockKg` uses nominal strip width (web plus two flanges
and two lips), and `grossKg` uses the solid cross-section. Neither deducts
holes. Default density is 7850 kg/m³. The bundled profiles have unspecified
yield strength. These calculations exclude bend radii, local buckling and
design resistance.

Run `haxeon test` from `steelkit/tests`.
