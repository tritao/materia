package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingFeature.CastingGeometry;
import materia.casting.CastingProfile.CastingSegment;
import std.json.JsonObject;
import std.json.JsonValue;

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
  public static function snapshot(raw:JsonValue):CastingRegion {
    var budget = new NodeBudget();
    return read(raw, 0, budget);
  }
  public static function copy(region:CastingRegion):CastingRegion return snapshot(write(region));

  public static function record(region:CastingRegion):JsonValue return write(copy(region));

  static function read(raw:JsonValue, depth:Int, budget:NodeBudget):CastingRegion {
    if (depth > MAX_DEPTH || ++budget.nodes > MAX_NODES) throw "Casting region expression exceeds limit";
    var obj = CastingRecordCodec.requireObject(raw, "casting region");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "placed":
        CastingRecordCodec.jsonFields(obj, ["kind", "geometry"]);
        var geometry = CastingRecordCodec.requireFieldObject(obj, "geometry", "casting region geometry");
        CastingRecordCodec.jsonFields(geometry, ["solid", "pose"]);
        var solid = CastingRecordCodec.jsonField(geometry, "solid");
        CastingRegion.Placed({
          solid: CastingFeature.CastingGeometrySolids.snapshot(solid == null ? JsonValue.Null : solid),
          pose: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(geometry, "pose"))
        });
      case "drafted":
        CastingRecordCodec.jsonFields(obj, ["kind", "featureId", "opening", "pose", "depth", "degrees"]);
        var id = CastingRecordCodec.jsonString(obj, "featureId");
        var openingRaw = CastingRecordCodec.jsonField(obj, "opening");
        var opening = CastingProfile.CastingProfileCodec.snapshot(openingRaw == null ? JsonValue.Null : openingRaw);
        var pose = CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(obj, "pose"));
        var height = CastingRecordCodec.jsonNumber(obj, "depth"),
          degrees = CastingRecordCodec.jsonNumber(obj, "degrees");
        CastingDraftSections.sections(id, opening, pose, height, degrees);
        CastingRegion.Drafted(id, opening, pose, height, degrees);
      case "union":
        CastingRecordCodec.jsonFields(obj, ["kind", "regions"]);
        CastingRegion.Union(children(obj, "regions", depth, budget, true));
      case "intersection":
        CastingRecordCodec.jsonFields(obj, ["kind", "regions"]);
        CastingRegion.Intersection(children(obj, "regions", depth, budget, true));
      case "difference":
        CastingRecordCodec.jsonFields(obj, ["kind", "body", "cuts"]);
        var bodyRaw = CastingRecordCodec.jsonField(obj, "body");
        var body = read(bodyRaw == null ? JsonValue.Null : bodyRaw, depth + 1, budget);
        CastingRegion.Difference(body, children(obj, "cuts", depth, budget, false));
      default:
        throw "Unknown casting region kind";
    };
  }
  static function children(obj:JsonObject,
      field:String, depth:Int, budget:NodeBudget, required:Bool):Array<CastingRegion> {
    var rows = CastingRecordCodec.jsonArray(obj, field);
    if (rows.length > MAX_NODES || (required && rows.length == 0)) throw "Invalid casting region operand count";
    var result = [for (row in rows) read(row, depth + 1, budget)];
    result.sort((a, b) -> std.Comparison.compare(key(write(a)), key(write(b))));
    return result;
  }
  static function write(region:CastingRegion, depth:Int = 0, ?budget:NodeBudget):JsonValue {
    if (budget == null) budget = new NodeBudget();
    if (depth > MAX_DEPTH || ++budget.nodes > MAX_NODES) throw "Casting region expression exceeds limit";
    return switch region {
      case Placed(geometry):
        materia.project.CanonicalJson.toJsonValue({
          kind: "placed",
          geometry: {
            solid: CastingFeature.CastingGeometrySolids.record(geometry.solid),
            pose: materia.assembly.AssemblyFrames.record(geometry.pose)
          }
        });
      case Drafted(id, opening, pose, height, degrees):
        materia.project.CanonicalJson.toJsonValue({
          kind: "drafted", featureId: id, opening: opening, pose: materia.assembly.AssemblyFrames.record(pose),
          depth: height, degrees: degrees
        });
      case Union(regions):
        materia.project.CanonicalJson.toJsonValue({
          kind: "union", regions: [for (child in regions) write(child, depth + 1, budget)]
        });
      case Intersection(regions):
        materia.project.CanonicalJson.toJsonValue({
          kind: "intersection", regions: [for (child in regions) write(child, depth + 1, budget)]
        });
      case Difference(body, cuts):
        materia.project.CanonicalJson.toJsonValue({
          kind: "difference",
          body: write(body, depth + 1, budget),
          cuts: [for (child in cuts) write(child, depth + 1, budget)]
        });
    };
  }
  /** Records contain only plain objects, arrays and scalar values at this point. */
  static function key(raw:JsonValue):String return materia.project.CanonicalJson.writeJson(raw);
}

private class NodeBudget {
  public var nodes:Int = 0;

  public function new() {}
}
