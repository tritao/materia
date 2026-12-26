package machines.web;

import componentkit.Blueprint.BlueprintFeature;
import componentkit.FeatureGraphLowerer;
import componentkit.FeatureGraphProgram;
import componentkit.FeatureGraphProgram.FeatureGraphProgramData;
import std.Int64;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Thin JSON serializer for Layer-1 `componentkit.FeatureGraphProgramData` programs consumed by
 * `machines/web/site/manifold-preview.wasm` in the browser configurator.
 */
class FeatureGraphProgramEncoder {
  /** Encode a `BlueprintFeature` graph via `componentkit.FeatureGraphProgram`. */
  public static function encodeFeatures(features:ReadonlyArray<BlueprintFeature>,
      ?explicitOutputId:String):Null<FeatureGraphProgramData> {
    return switch FeatureGraphProgram.fromFeatures(features, 0, "", explicitOutputId) {
      case Ok(prog): prog;
      case Err(_): null;
    };
  }

  /** Lower and encode a `.part.hxon` source string via `componentkit.FeatureGraphLowerer`. */
  public static function lowerHxonPart(source:String,
      ?params:Map<String, Value>):Null<FeatureGraphProgramData> {
    return switch FeatureGraphLowerer.lowerHxonPart(source, params) {
      case Ok(prog): prog;
      case Err(_): null;
    };
  }

  /** Build a fallback box centered at `(cx, cy, cz)` with extents `(sx, sy, sz)`. */
  public static function encodeFallbackBox(sx:Float, sy:Float, sz:Float, cx:Float, cy:Float,
      cz:Float):FeatureGraphProgramData {
    return FeatureGraphProgram.fallbackBox(sx, sy, sz, cx, cy, cz);
  }

  /** Serialize a `FeatureGraphProgramData` into compact JSON fields for `previewScene.parts`. */
  public static function programJsonFields(program:FeatureGraphProgramData):Array<JsonField> {
    final opsJson:Array<JsonValue> = [];
    for (op in program.ops) {
      opsJson.push(Object(JsonObject.of([
        new JsonField("opcode", Integer(Int64.ofInt(op.opcode))),
        new JsonField("flags", Integer(Int64.ofInt(op.flags))),
        new JsonField("target", Integer(Int64.ofInt(op.target))),
        new JsonField("tool", Integer(Int64.ofInt(op.tool))),
        new JsonField("a", List([num(op.ax), num(op.ay), num(op.az)])),
        new JsonField("b", List([num(op.bx), num(op.by), num(op.bz)])),
        new JsonField("c", List([num(op.cx), num(op.cy), num(op.cz)])),
        new JsonField("p0", num(op.p0)),
        new JsonField("p1", num(op.p1)),
        new JsonField("p2", num(op.p2)),
        new JsonField("p3", num(op.p3)),
        new JsonField("profileLoopOffset", Integer(Int64.ofInt(op.profileLoopOffset))),
        new JsonField("profileLoopCount", Integer(Int64.ofInt(op.profileLoopCount)))
      ])));
    }
    return [
      new JsonField("outputOpIndex", Integer(Int64.ofInt(program.outputOpIndex))),
      new JsonField("ops", List(opsJson)),
      new JsonField("profileXy", List([for (v in program.profileXy) num(v)])),
      new JsonField("profileLoopCounts", List([for (c in program.profileLoopCounts) Integer(Int64.ofInt(c))]))
    ];
  }

  static function num(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
