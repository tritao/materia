package cadkit.parametric;

import cadkit.Shape;
import cadkit.parametric.DocumentHxdCompiler.CompileOutput;
import cadkit.parametric.DocumentHxdCompiler.FeatureEntry;
import cadkit.parametric.DocumentHxdProjection.ProjectionResult;
import cadkit.parametric.DocumentHxdSchema.HxdPart;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.schema.Binding;
import std.schema.HxdDocument;
import std.schema.Schema;

/**
 * Bound `.part.hxd` parametric CAD document backed by a live `cadkit.parametric.Document`.
 *
 * Literal parameter edits use `Binding.editProjected` and `Evaluator.evaluatedKeys()` to
 * update only dirty CAD features in place and keep clean upstream/sibling OCCT shapes cached.
 */
class DocumentHxd implements std.Disposable {
  public final hxd:HxdDocument<HxdPart>;
  public final document:Document;
  public final lastEvaluatedKeys:Array<String>;
  public final lastReusedKeys:Array<String>;
  public final lastDirtyFeatureBlockIds:Array<String>;
  public final lastRecomputedFeatureCount:Int;
  public final lastEditWasIncremental:Bool;
  final mmPerUnit:Float;
  final entriesByPath:Map<String, FeatureEntry>;
  final entriesByBlockId:Map<String, FeatureEntry>;
  final elementsByBodyId:Map<String, Element>;

  function new(hxd:HxdDocument<HxdPart>,
      compiled:CompileOutput,
      lastEvaluatedKeys:Array<String>,
      lastReusedKeys:Array<String>,
      lastDirtyFeatureBlockIds:Array<String>,
      lastRecomputedFeatureCount:Int,
      lastEditWasIncremental:Bool) {
    this.hxd = hxd;
    this.document = compiled.document;
    this.mmPerUnit = compiled.mmPerUnit;
    this.entriesByPath = compiled.entriesByPath;
    this.entriesByBlockId = compiled.entriesByBlockId;
    this.elementsByBodyId = compiled.elementsByBodyId;
    this.lastEvaluatedKeys = lastEvaluatedKeys;
    this.lastReusedKeys = lastReusedKeys;
    this.lastDirtyFeatureBlockIds = lastDirtyFeatureBlockIds;
    this.lastRecomputedFeatureCount = lastRecomputedFeatureCount;
    this.lastEditWasIncremental = lastEditWasIncremental;
  }

  public var binding(get, never):Binding<HxdPart>;

  function get_binding():Binding<HxdPart> return hxd.binding;

  public var source(get, never):String;

  function get_source():String return hxd.source;

  public var part(get, never):HxdPart;

  function get_part():HxdPart return hxd.value;

  /** Primary evaluated OCCT solid/shape output of the parametric document. */
  public function result():Shape return document.result();

  /** Parse a `.part.hxd` source string and compile it to a live `cadkit.parametric.Document`. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<DocumentHxd, String> {
    final resolvedContext = context ?? Units.metricMm();
    final doc = schema == null
      ? try DocumentHxdSchema.open(source, resolvedContext)
      : try HxdDocument.open<HxdPart>(source, schema, resolvedContext);
    return fromHxdDocument(doc);
  }

  /** Compile an already-bound `HxdDocument<HxdPart>` into a fresh live `cadkit.parametric.Document`. */
  public static function fromHxdDocument(hxd:HxdDocument<HxdPart>):Result<DocumentHxd, String> {
    return buildFresh(hxd);
  }

  /** Load a `.part.hxd` file from disk and compile it to a live `cadkit.parametric.Document`. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<DocumentHxd, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  static function buildFresh(hxd:HxdDocument<HxdPart>):Result<DocumentHxd, String> {
    final compiled = try DocumentHxdCompiler.compile(hxd.binding);
    final dirtyIds:Array<String> = [];
    for (id in compiled.entriesByBlockId.keys()) dirtyIds.push(id);
    return Ok(new DocumentHxd(hxd,
      compiled,
      hxd.model.evaluatedKeys(),
      hxd.model.reusedKeys(),
      dirtyIds,
      compiled.document.lastRecomputeFeatureCount,
      false));
  }

  /** Look up an authored HXD block by its `#id`. */
  public function blockById(id:String):Null<Block> return hxd.blockById(id);

  /** Look up the compiled CadKit output `Feature` for an HXD feature block `#id`. */
  public function featureByBlockId(id:String):Null<Feature> {
    final entry = entriesByBlockId.get(id);
    return entry == null ? null : entry.outputFeature;
  }

  /** Look up the enclosing `body` label for an HXD feature block `#id`, or `null` if top-level. */
  public function bodyOfBlockId(id:String):Null<String> {
    final entry = entriesByBlockId.get(id);
    return entry == null ? null : entry.bodyName;
  }

  /** Look up the compiled CadKit `Element` created for an HXD `body` block `#id`. */
  public function bodyElementByBlockId(id:String):Null<Element> return elementsByBodyId.get(id);

  /**
   * Apply lossless literal field edits via `HxdDocument.editProjected` and `Evaluator.evaluatedKeys()`.
   *
   * When every dirty feature field maps to an editable CadKit feature parameter, only those dirty
   * features are updated inside a transactional recompute so clean OCCT features stay cached.
   * Structural or non-parameter field edits fall back cleanly to a full rebuild.
   */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<DocumentHxd, String> {
    var projection:Null<ProjectionResult> = null;
    final nextHxd = try hxd.editProjected(changes, evaluator -> {
      final result = DocumentHxdProjection.projectIncremental(binding.value, entriesByPath, evaluator);
      projection = result;
      return result.projected;
    });

    final proj = projection;
    if (proj != null && proj.canApplyInPlace) {
      return applyIncrementalRecompute(nextHxd, proj);
    }
    return buildFresh(nextHxd);
  }

  /** Losslessly edit a single literal field by block `#id` (or block path) and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<DocumentHxd, String> {
    final block = hxd.findBlock(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final field = block.field(fieldName);
    if (field == null) return Err('Missing field $fieldName on block #$blockId');
    return edit([{field: field, value: value}]);
  }

  /** Losslessly insert or replace a field expression via `HxdDocument.setField` and recompile. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.setField(blockId, fieldName, expressionText, replace));
  }

  /** Losslessly remove an optional field assignment via `HxdDocument.removeField` and recompile. */
  public function removeField(blockId:String, fieldName:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.removeField(blockId, fieldName));
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the part document. */
  public function restructure(changes:Array<StructureEdit>):Result<DocumentHxd, String> {
    return buildFresh(try hxd.restructure(changes));
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.renameBlock(blockId, newLabel));
  }

  /** Move a feature block to a different `body` or back to root `part` losslessly. */
  public function moveBlock(blockId:String, targetParentId:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.moveBlock(blockId, targetParentId));
  }

  /** Insert a new child block fragment into `parentBlockId` losslessly and recompile. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.insertBlock(parentBlockId, blockSource));
  }

  /** Delete an unreferenced block losslessly and recompile. */
  public function deleteBlock(blockId:String):Result<DocumentHxd, String> {
    return buildFresh(try hxd.deleteBlock(blockId));
  }

  /** Release the underlying `cadkit.parametric.Document` native OCCT resources (idempotent). */
  public function close():Void {
    if (!document.isClosed()) document.close();
  }

  public function dispose():Void {
    close();
  }

  function applyIncrementalRecompute(nextHxd:HxdDocument<HxdPart>,
      proj:ProjectionResult):Result<DocumentHxd, String> {
    final evaluator = nextHxd.model;
    final transaction = document.beginTransaction();
    try {
      for (path in proj.dirtyPaths) {
        final entry = entriesByPath.get(path);
        if (entry == null) continue;
        DocumentHxdProjection.applyDirtyFeatureParameters(entry, evaluator, mmPerUnit);
      }
      document.recompute();
      transaction.commit();
      return Ok(new DocumentHxd(nextHxd, {
        document: document,
        mmPerUnit: mmPerUnit,
        entriesByPath: entriesByPath,
        entriesByBlockId: entriesByBlockId,
        elementsByBodyId: elementsByBodyId
      },
        evaluator.evaluatedKeys(),
        evaluator.reusedKeys(),
        proj.dirtyBlockIds,
        document.lastRecomputeFeatureCount,
        true));
    } catch (error:Exception) {
      transaction.cancel();
      return Err(error.message);
    }
  }
}
