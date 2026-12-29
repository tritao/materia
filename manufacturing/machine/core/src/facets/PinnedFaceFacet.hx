package materia.machine.facets;

import materia.component.Blueprint;
import materia.machine.facets.BoltedFaceFacet.BoltHole2D;
import std.expression.Value;
import std.units.Length;

/**
 * Pure-data dowel-pin locating face facet (`machinekit.pinned-face`).
 *
 * Mirrors `materia.machine.component.PinnedFace` with `BlueprintPose` and `std.units.Length`
 * (zero CadKit or native dependency).
 */
struct PinnedFaceFacet {
  public static inline final KIND = "machinekit.pinned-face";
  /** Minimum engagement in pin diameters for each mated part. */
  public static inline final ENGAGEMENT_DIAMETERS:Float = 1.0;
  /** Air relief left at the bottom of a blind dowel bore (1 mm). */
  public static final RELIEF:Length = Length.mm(1.0);

  public final id:String;
  public final pose:BlueprintPose;
  public final holes:Array<BoltHole2D>;
  public final diameter:Length;
  public final depth:Length;
  public final through:Bool = false;
  public final drawn:Bool = false;
  public final fit:String = "H7";
  public final portName:Null<String> = null;

  /** Usable engagement depth in this part (subtracts blind-bore air relief when not `through`). */
  public function usableDepth():Length return through ? depth : depth - RELIEF;

  /** Minimum engagement depth required by `ENGAGEMENT_DIAMETERS`. */
  public function minimumEngagement():Length return diameter * ENGAGEMENT_DIAMETERS;

  public function validate():Result<Void, String> {
    if (id.trim() == "") return Err("PinnedFaceFacet needs a non-empty id");
    if (!pose.isValid()) return Err('PinnedFaceFacet "$id" has an invalid pose');
    if (holes.length == 0) return Err('PinnedFaceFacet "$id" lists no holes');
    for (h in holes) {
      if (!h.x.isFinite() || !h.y.isFinite()) return Err('PinnedFaceFacet "$id" has a non-finite hole');
    }
    if (!diameter.isFinite() || diameter <= Length.zero() || !depth.isFinite() || depth <= Length.zero())
      return Err('PinnedFaceFacet "$id" needs positive diameter and depth');
    if (fit.trim() == "") return Err('PinnedFaceFacet "$id" needs a non-empty fit tolerance');
    return Ok();
  }

  public function toFacet():BlueprintFacet {
    final fields:Map<String, Value> = [
      "id" => Text(id),
      "pose" => FacetCodec.encodePose(pose),
      "holes" => List([for (h in holes) h.toValue()]),
      "diameter" => FacetCodec.lengthValue(diameter),
      "depth" => FacetCodec.lengthValue(depth),
      "through" => Boolean(through),
      "drawn" => Boolean(drawn),
      "fit" => Text(fit)
    ];
    if (portName != null && portName.trim() != "") fields.set("portName", Text(portName));
    return BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<PinnedFaceFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final rawHoles = try FacetCodec.requireList(f, "holes");
    final holes:Array<BoltHole2D> = [];
    for (item in rawHoles) holes.push(try BoltHole2D.fromValue(item));
    final decoded = PinnedFaceFacet(try FacetCodec.requireText(f, "id"), try FacetCodec.decodePose(f, "pose"),
      holes, try FacetCodec.requireLength(f, "diameter"), try FacetCodec.requireLength(f, "depth"),
      try FacetCodec.optionalBool(f, "through", false), try FacetCodec.optionalBool(f, "drawn", false),
      (try FacetCodec.optionalText(f, "fit")) ?? "H7", try FacetCodec.optionalText(f, "portName"));
    _ = try decoded.validate();
    return Ok(decoded);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<PinnedFaceFacet>, String> {
    final out:Array<PinnedFaceFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }
}
