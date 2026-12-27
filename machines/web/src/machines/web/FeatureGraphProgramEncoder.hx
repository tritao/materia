package machines.web;

import cadkit.ir.FeatureGraphLowerer;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import componentkit.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.JsonField;

/**
 * Thin adapter over Layer-1 `cadkit.ir.FeatureGraphProgram` for `machines/web` preview scenes.
 */
class FeatureGraphProgramEncoder {
  /** Encode a `BlueprintFeature` graph via `cadkit.ir.FeatureGraphProgram`. */
  public static function encodeFeatures(features:ReadonlyArray<BlueprintFeature>,
      ?explicitOutputId:String):Null<FeatureGraphProgramData> {
    return switch FeatureGraphProgram.fromFeatures(features, 0, "", explicitOutputId) {
      case Ok(prog): prog;
      case Err(_): null;
    };
  }

  /** Lower and encode a `.part.hxon` source string via `cadkit.ir.FeatureGraphLowerer`. */
  public static function lowerHxonPart(source:String,
      ?params:Map<String, Value>,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Null<FeatureGraphProgramData> {
    return switch FeatureGraphLowerer.lowerHxonPart(source, params, 0, null, null, importedMeshesBySha) {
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
