package materia.cad.parametric;

import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import std.document.Block;
import std.expression.Evaluator;
import std.schema.BlockHeader;

/** Output of compiling one extension HXON block into a live `materia.cad.parametric.Document`. */
typedef PartHxonBuildResult = {
  final header:BlockHeader;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final isActive:Bool;
  final isSolid:Bool;
}

/**
 * Open, domain-neutral extension contract for compiling and incrementally projecting
 * domain-specific `.part.hxon` blocks (such as sheet metal, weldments, piping, or external
 * plugins) without coupling `materia-cad` (`L3`) or `materia.cad.commands` (`L4`) to them.
 */
interface PartHxonExtension {
  /** Stable identifier for this extension (e.g. `"cadkit.sheetmetal"`). */
  function id():String;

  /** HXON block kinds handled by this extension (e.g. `["sheetBase", "sheetFlange", ...]`). */
  function blockKinds():Array<String>;

  /** Compiles one block whose `kind` is in `blockKinds()` into `doc`, or returns null if unhandled. */
  function compileBlock(kind:String, path:String, block:Block, part:HxonPart, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):Null<PartHxonBuildResult>;

  /** Returns the upstream base solid for a feature owned by this extension, or null. */
  function baseSolid(feature:Feature):Null<Feature>;

  /** Whether `fieldName` on a block of `kind` can be updated incrementally via parameter binding. */
  function isEditableField(kind:String, fieldName:String):Bool;

  /** Applies dirty evaluated HXON parameters onto an already-built extension feature. */
  function applyDirtyParameters(kind:String, prefix:String, feature:Feature, evaluator:Evaluator,
      mmPerUnit:Float):Void;

  /** Optional material identifier for `doc` (used by title blocks/drawings), or null if unspecified. */
  function materialId(_doc:DocumentHxon):Null<String> return null;
}
