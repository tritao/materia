package machines.web;

import componentkit.Blueprint.BlueprintFeature;
import componentkit.FeatureGraphLowerer;
import componentkit.FeatureGraphProgram;
import componentkit.FeatureGraphProgram.FeatureGraphProgramData;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.JsonField;

/**
 * Thin adapter over Layer-1 `componentkit.FeatureGraphProgram` for `machines/web` preview scenes.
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

  /** Serialize a `FeatureGraphProgramData` into compact JSON fields via `FeatureGraphProgram.toJsonFields`. */
  public static function programJsonFields(program:FeatureGraphProgramData):Array<JsonField>
    return FeatureGraphProgram.toJsonFields(program);
}
