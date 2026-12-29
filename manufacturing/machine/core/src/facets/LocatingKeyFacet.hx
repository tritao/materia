package materia.machine.facets;

import materia.component.Blueprint;
import std.expression.Value;
import std.units.Area;
import std.units.Length;

/**
 * Pure-data locating shoulder or key facet (`machinekit.locating-key`).
 *
 * Mirrors `materia.machine.component.LocatingKey` with `std.units.{Length, Area}` so shear/bearing
 * capacity checks (`JointSlip` / `BlueprintIntegrity`) operate without CadKit.
 */
struct LocatingKeyFacet {
  public static inline final KIND = "machinekit.locating-key";

  /** Names the `BoltedFaceFacet.id` on this component that the key locates. */
  public final face:String;
  /** Step height proud of the mating plane. */
  public final height:Length;
  /** Key extent across the shear/thrust direction. */
  public final length:Length;
  /** Root shear thickness of the step carrying the thrust load. */
  public final thickness:Length;

  /** Bearing contact area (`height * length`). */
  public function bearingArea():Area return height * length;

  /** Root shear area (`thickness * length`). */
  public function rootShearArea():Area return thickness * length;

  /** Limiting shear/bearing area counted by `JointSlip`. */
  public function effectiveArea():Area return bearingArea().min(rootShearArea());

  public function validate():Result<Void, String> {
    if (face.trim() == "") return Err("LocatingKeyFacet needs a non-empty face id");
    if (!height.isFinite() || height <= Length.zero()) return Err('LocatingKeyFacet "$face" needs positive height');
    if (!length.isFinite() || length <= Length.zero()) return Err('LocatingKeyFacet "$face" needs positive length');
    if (!thickness.isFinite() || thickness <= Length.zero())
      return Err('LocatingKeyFacet "$face" needs positive thickness');
    return Ok();
  }

  public function toFacet():BlueprintFacet {
    return BlueprintFacet(KIND, [
      "face" => Text(face),
      "height" => FacetCodec.lengthValue(height),
      "length" => FacetCodec.lengthValue(length),
      "thickness" => FacetCodec.lengthValue(thickness)
    ]);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<LocatingKeyFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final decoded = LocatingKeyFacet(try FacetCodec.requireText(f, "face"),
      try FacetCodec.requireLength(f, "height"), try FacetCodec.requireLength(f, "length"),
      try FacetCodec.requireLength(f, "thickness"));
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<LocatingKeyFacet>, String> {
    final out:Array<LocatingKeyFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }
}
