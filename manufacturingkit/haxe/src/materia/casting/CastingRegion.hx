package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingFeature.CastingGeometry;
import materia.casting.CastingProfile.CastingSegment;

/** Exact finished-region expression. Bounds are stock/layout data only; these
 * operations are evaluated by the geometry backend, without box substitution.
 */
enum CastingRegion {
  Placed(geometry:CastingGeometry);
  Drafted(featureId:String, opening:Array<CastingSegment>, pose:AssemblyFrame, depth:Float, degrees:Float);
  Union(regions:Array<CastingRegion>);
  Intersection(regions:Array<CastingRegion>);
  Difference(body:CastingRegion, cuts:Array<CastingRegion>);
}

/** Strict expression records; the containing document owns its schema version.
 * Commutative operands have canonical order. Size/depth budgets apply across
 * the whole tree, including typed enum inputs, before recursive serialization.
 */
class CastingRegionCodec {
  public static inline var MAX_NODES = 2048;
  public static inline var MAX_DEPTH = 32;
  public static function snapshot(raw:Dynamic):CastingRegion {
    var budget = new NodeBudget();
    return read(raw, 0, budget);
  }
  public static function copy(region:CastingRegion):CastingRegion return snapshot(write(region));

  public static function record(region:CastingRegion):Dynamic return write(copy(region));

  static function read(raw:Dynamic, depth:Int, budget:NodeBudget):CastingRegion {
    if (depth > MAX_DEPTH || ++budget.nodes > MAX_NODES) throw "Casting region expression exceeds limit";
    return switch CastingRecordCodec.string(raw, "kind") {
      case "placed":
        CastingFeatureCodec.fields(raw, ["kind", "geometry"]);
        var geometry = CastingRecordCodec.field(raw, "geometry");
        CastingFeatureCodec.fields(geometry, ["solid", "pose"]);
        CastingRegion.Placed({
          solid: CastingFeature.CastingGeometrySolids.snapshot(CastingRecordCodec.field(geometry, "solid")),
          pose: CastingRecordCodec.frame(CastingRecordCodec.field(geometry, "pose"))
        });
      case "drafted":
        CastingFeatureCodec.fields(raw, ["kind", "featureId", "opening", "pose", "depth", "degrees"]);
        var id = CastingRecordCodec.string(raw,
          "featureId"),
          opening = CastingProfile.CastingProfileCodec.snapshot(CastingRecordCodec.field(raw,
            "opening"));
        var pose = CastingRecordCodec.frame(CastingRecordCodec.field(raw, "pose"));
        var height = CastingRecordCodec.number(raw, "depth"), degrees = CastingRecordCodec.number(raw, "degrees");
        CastingDraftSections.sections(id, opening, pose, height, degrees);
        CastingRegion.Drafted(id, opening, pose, height, degrees);
      case "union":
        CastingFeatureCodec.fields(raw, ["kind", "regions"]);
        CastingRegion.Union(children(raw, "regions", depth, budget, true));
      case "intersection":
        CastingFeatureCodec.fields(raw, ["kind", "regions"]);
        CastingRegion.Intersection(children(raw, "regions", depth, budget, true));
      case "difference":
        CastingFeatureCodec.fields(raw, ["kind", "body", "cuts"]);
        var body = read(CastingRecordCodec.field(raw, "body"), depth + 1, budget);
        CastingRegion.Difference(body, children(raw, "cuts", depth, budget, false));
      default:
        throw "Unknown casting region kind";
    };
  }
  static function children(raw:Dynamic,
      field:String, depth:Int, budget:NodeBudget, required:Bool):Array<CastingRegion> {
    var rows = CastingRecordCodec.array(raw, field);
    if (rows.length > MAX_NODES || (required && rows.length == 0)) throw "Invalid casting region operand count";
    var result = [for (row in rows) read(row, depth + 1, budget)];
    result.sort((a, b) -> std.Comparison.compare(key(write(a)), key(write(b))));
    return result;
  }
  static function write(region:CastingRegion, depth:Int = 0, ?budget:NodeBudget):Dynamic {
    if (budget == null) budget = new NodeBudget();
    if (depth > MAX_DEPTH || ++budget.nodes > MAX_NODES) throw "Casting region expression exceeds limit";
    return switch region {
      case Placed(geometry):
        {
          kind: "placed",
          geometry: {solid: CastingFeature.CastingGeometrySolids.record(geometry.solid), pose: geometry.pose}
        };
      case Drafted(id, opening, pose, height, degrees):
        {kind: "drafted", featureId: id, opening: opening, pose: pose, depth: height, degrees: degrees};
      case Union(regions):
        {kind: "union", regions: [for (child in regions) write(child, depth + 1, budget)]};
      case Intersection(regions):
        {kind: "intersection", regions: [for (child in regions) write(child, depth + 1, budget)]};
      case Difference(body, cuts):
        {
          kind: "difference",
          body: write(body, depth + 1, budget),
          cuts: [for (child in cuts) write(child, depth + 1, budget)]
        };
    };
  }
  /** Records contain only plain objects, arrays and scalar values at this point. */
  static function key(raw:Dynamic):String return materia.project.CanonicalJson.write(raw);
}

private class NodeBudget {
  public var nodes:Int = 0;

  public function new() {}
}
