package machines.web;

import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.PartBodySource;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.JsonField;

/**
 * Thin adapter over Layer-1 `materia.cad.ir.FeatureGraphLowerer` and `FeatureGraphProgram` for
 * `machines/web` preview scenes.
 */
class FeatureGraphProgramEncoder {
  /** Lower and encode any single-part `PartBodySource` (`Features` or `HxonSource`). */
  public static function lowerPart(source:PartBodySource,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Null<FeatureGraphProgramData> {
    return switch FeatureGraphLowerer.lowerPartProgram(source, {importedMeshesBySha: importedMeshesBySha}) {
      case Ok(prog): prog;
      case Err(_): null;
    };
  }

  /** Encode a `BlueprintFeature` graph via the unified `FeatureGraphLowerer.lowerPartProgram` pipeline. */
  public static function encodeFeatures(features:ReadonlyArray<BlueprintFeature>,
      ?explicitOutputId:String):Null<FeatureGraphProgramData> {
    return switch FeatureGraphLowerer.lowerPartProgram(Features(features), {targetOutputId: explicitOutputId}) {
      case Ok(prog): prog;
      case Err(_): null;
    };
  }

  /** Lower and encode a `.part.hxon` source string via the unified `FeatureGraphLowerer.lowerPartProgram` pipeline. */
  public static function lowerHxonPart(source:String,
      ?params:Map<String, Value>,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Null<FeatureGraphProgramData> {
    return lowerPart(HxonSource("", source, params ?? Map()), importedMeshesBySha);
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
