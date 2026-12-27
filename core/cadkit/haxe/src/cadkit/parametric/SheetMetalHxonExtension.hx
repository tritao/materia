package cadkit.parametric;

import cadkit.parametric.DocumentHxonSchema.HxonPartSheetBase;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetCorner;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetFlange;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetHem;
import cadkit.parametric.DocumentHxonSchema.HxonPartSheetRip;
import std.expression.Evaluator;
import std.schema.BlockHeader;

/** Output of compiling one sheet-metal HXON block into a live `cadkit.parametric.Document`. */
typedef HxonSheetBuildResult = {
  final header:BlockHeader;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final isActive:Bool;
  final isSolid:Bool;
}

/**
 * Explicit extension boundary for compiling and projecting sheet-metal `.part.hxon` blocks
 * without coupling `cadkit` (`L3`) to `cadkit.sheetmetal` (`L4`).
 */
interface SheetMetalHxonExtension {
  function compileSheetBase(path:String, data:HxonPartSheetBase, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):HxonSheetBuildResult;
  function compileSheetFlange(path:String, data:HxonPartSheetFlange, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):HxonSheetBuildResult;
  function compileSheetHem(path:String, data:HxonPartSheetHem, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):HxonSheetBuildResult;
  function compileSheetRip(path:String, data:HxonPartSheetRip, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):HxonSheetBuildResult;
  function compileSheetCorner(path:String, data:HxonPartSheetCorner, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):HxonSheetBuildResult;
  function baseSolid(feature:Feature):Null<Feature>;
  function isEditableField(kind:String, fieldName:String):Bool;
  function applyDirtyParameters(kind:String, prefix:String, feature:Feature, evaluator:Evaluator,
      mmPerUnit:Float):Void;
}
