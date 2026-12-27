package aec.web;

import archkit.BuildingScene;
import archkit.Plan;
import archkit.ServiceLayout.ServiceRoutes;
import framingkit.OrientedBox as FramingBoxes;
import framingkit.ResolvedFraming;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Thin WebGL JSON serializer over the shared pure-data `archkit.BuildingScene` model.
 *
 * Emits lightweight box, indexed mesh, and MEP pipe JSON in millimetres (Z-up), preserving the
 * exact schema consumed by `aec/web/site/viewport.js` (layers, storey tags, `isRoof`, pick IDs).
 */
class AecWebSceneBuilder {
  public static function build(plan:Plan, framing:ResolvedFraming, routes:ServiceRoutes):JsonValue {
    final scene = BuildingScene.fromPlan(plan, routes, FramingBoxes.taggedSteel(framing));
    return toJson(scene);
  }

  public static function toJson(scene:BuildingScene):JsonValue {
    final boxes:Array<JsonValue> = [];
    for (b in scene.boxes) {
      final fields:Array<JsonField> = [
        JsonField("id", Text(b.id)),
        JsonField("label", Text(b.label)),
        JsonField("kind", Text(b.kind)),
        JsonField("layer", Text(b.layer)),
        JsonField("storey", Text(b.storey)),
        JsonField("isRoof", Bool(b.isRoof)),
        JsonField("color", Text(b.colorHex())),
        JsonField("opacity", Number(b.opacity)),
        JsonField("c", List([mm(b.cx), mm(b.cy), mm(b.cz)])),
        JsonField("h", List([mm(b.hx), mm(b.hy), mm(b.hz)]))
      ];
      final axes = b.axes;
      if (axes != null) {
        fields.push(JsonField("a", List([for (v in axes) axisVal(v)])));
      }
      boxes.push(Object(JsonObject.of(fields)));
    }

    final meshes:Array<JsonValue> = [];
    for (m in scene.meshes) {
      meshes.push(Object(JsonObject.of([
        JsonField("id", Text(m.id)),
        JsonField("label", Text(m.label)),
        JsonField("kind", Text(m.kind)),
        JsonField("layer", Text(m.layer)),
        JsonField("storey", Text(m.storey)),
        JsonField("isRoof", Bool(m.isRoof)),
        JsonField("color", Text(m.colorHex())),
        JsonField("opacity", Number(m.opacity)),
        JsonField("positions", List([for (p in m.positions) mm(p)])),
        JsonField("indices", List([for (i in m.indices) Integer(i)]))
      ])));
    }

    final pipes:Array<JsonValue> = [];
    for (p in scene.pipes) {
      pipes.push(Object(JsonObject.of([
        JsonField("id", Text(p.id)),
        JsonField("label", Text(p.label)),
        JsonField("kind", Text(p.kind)),
        JsonField("system", Text(p.system)),
        JsonField("layer", Text(p.layer)),
        JsonField("storey", Text(p.storey)),
        JsonField("isRoof", Bool(p.isRoof)),
        JsonField("color", Text(p.colorHex())),
        JsonField("diameter", Integer(p.diameter)),
        JsonField("a", List([mm(p.ax), mm(p.ay), mm(p.az)])),
        JsonField("b", List([mm(p.bx), mm(p.by), mm(p.bz)]))
      ])));
    }

    final bounds = scene.bounds;
    return Object(JsonObject.of([
      JsonField("bounds", Object(JsonObject.of([
        JsonField("min", List([mm(bounds.minX), mm(bounds.minY), mm(bounds.minZ)])),
        JsonField("max", List([mm(bounds.maxX), mm(bounds.maxY), mm(bounds.maxZ)]))
      ]))),
      JsonField("counts", Object(JsonObject.of([
        JsonField("boxes", Integer(boxes.length)),
        JsonField("meshes", Integer(meshes.length)),
        JsonField("pipes", Integer(pipes.length))
      ]))),
      JsonField("boxes", List(boxes)),
      JsonField("meshes", List(meshes)),
      JsonField("pipes", List(pipes))
    ]));
  }

  static function mm(v:Float):JsonValue return Number(v.roundTo(1));

  static function axisVal(v:Float):JsonValue return Number(v.roundTo(4));
}
