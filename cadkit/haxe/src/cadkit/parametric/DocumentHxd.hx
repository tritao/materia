package cadkit.parametric;

import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxdSchema.HxdPart;
import cadkit.parametric.DocumentHxdSchema.HxdPartBlock;
import cadkit.parametric.DocumentHxdSchema.HxdPartBody;
import cadkit.parametric.DocumentHxdSchema.HxdPartBoolean;
import cadkit.parametric.DocumentHxdSchema.HxdPartChamfer;
import cadkit.parametric.DocumentHxdSchema.HxdPartConstrained;
import cadkit.parametric.DocumentHxdSchema.HxdPartCylinder;
import cadkit.parametric.DocumentHxdSchema.HxdPartExtrude;
import cadkit.parametric.DocumentHxdSchema.HxdPartFillet;
import cadkit.parametric.DocumentHxdSchema.HxdPartHole;
import cadkit.parametric.DocumentHxdSchema.HxdPartParam;
import cadkit.parametric.DocumentHxdSchema.HxdPartProfile;
import cadkit.parametric.DocumentHxdSchema.HxdPartRevolve;
import cadkit.parametric.DocumentHxdSchema.HxdPartSketch;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.DraftFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.DocumentHxdSchema.HxdPartSweep;
import cadkit.parametric.DocumentHxdSchema.HxdPartLoft;
import cadkit.parametric.DocumentHxdSchema.HxdPartShell;
import cadkit.parametric.DocumentHxdSchema.HxdPartDraft;
import cadkit.parametric.DocumentHxdSchema.HxdPartLinearPattern;
import cadkit.parametric.DocumentHxdSchema.HxdPartCircularPattern;
import cadkit.parametric.DocumentHxdSchema.HxdPartMirror;
import cadkit.parametric.features.SketchFeature;
import spatialkit.LengthUnit;
import spatialkit.Millimetres;
import spatialkit.Radians;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxdDocument;
import std.schema.HxdPath;
import std.schema.Quantity;
import std.schema.Schema;

/** An authored operation ends at its output, after any generated tools. */
typedef HxdTimelineStep = {
  final id:String;
  final label:String;
  final kind:String;
  final nativeIndex:Int;
  final active:Bool;
}

/** Face indices belong to exactly one evaluated display shape. */
typedef HxdFaceIndex = {
  final names:Map<Int, String>;
  final owners:Map<Int, String>;
  final byStep:Map<String, Array<Int>>;
}

private typedef FeatureEntry = {
  final kind:String;
  final path:String;
  final blockId:Null<String>;
  final label:String;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final bodyName:Null<String>;
  final solid:Bool;
}

private typedef CompileOutput = {
  final document:Document;
  final mmPerUnit:Float;
  final entriesByPath:Map<String, FeatureEntry>;
  final entriesByBlockId:Map<String, FeatureEntry>;
  final elementsByBodyId:Map<String, Element>;
  final hasProjections:Bool;
}

private typedef ProjectionResult = {
  final canApplyInPlace:Bool;
  final dirtyPaths:Array<String>;
  final dirtyBlockIds:Array<String>;
  final projected:Null<HxdPart>;
}

/**
 * Bound `.part.hxd` parametric CAD document backed by a live `cadkit.parametric.Document`.
 *
 * Literal parameter edits use `Binding.editProjected` and `Evaluator.evaluatedKeys()` to
 * update only dirty CAD features in place and keep clean upstream/sibling OCCT shapes cached.
 */
class DocumentHxd {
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
  final hasProjections:Bool;

  function new(hxd:HxdDocument<HxdPart>,
      compiled:CompileOutput,
      lastEvaluatedKeys:Array<String>,
      lastReusedKeys:Array<String>,
      lastDirtyFeatureBlockIds:Array<String>,
      lastRecomputedFeatureCount:Int,
      lastEditWasIncremental:Bool) {
    this.hxd = hxd;
    this.document = compiled.document;
    this.hasProjections = compiled.hasProjections;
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

  public function timeline():Array<HxdTimelineStep> {
    final outputs = new Map<Int, FeatureEntry>();
    for (entry in entriesByPath) outputs.set(entry.outputFeature.id.toInt(), entry);
    final steps:Array<HxdTimelineStep> = [];
    for (index in 0...document.featureCount()) {
      final entry = outputs.get(document.featureAt(index).id.toInt());
      if (entry == null) continue;
      var kind = entry.kind;
      if (kind == "extrude") {
        if (entry.outputFeature is PocketFeature) kind = "pocket";
        else if (entry.outputFeature is BooleanFeature) kind = "pad";
      }
      final id = entry.blockId ?? entry.path;
      steps.push({id:id, label:entry.label == "" ? kind + " #" + id : entry.label, kind:kind, nativeIndex:index, active:entry.outputFeature.active});
    }
    return steps;
  }

  /** A pick selects the consuming operation. An explicitly authored cutter can also show its contribution. */
  public function faceIndex():HxdFaceIndex {
    final ids = new Map<Int, String>();
    for (entry in entriesByPath) ids.set(entry.outputFeature.id.toInt(), entry.blockId ?? entry.path);
    final names = new Map<Int, String>();
    final owners = new Map<Int, String>();
    final byStep = new Map<String, Array<Int>>();
    function include(id:String, index:Int):Void {
      final faces = byStep.get(id) ?? [];
      faces.push(index);
      byStep.set(id, faces);
    }
    for (face in TimelineModel.faceOrigins(document)) {
      final maker = ids.get(face.creator);
      final owner = ids.get(face.owner) ?? maker;
      if (owner == null) continue;
      names.set(face.index, face.name);
      owners.set(face.index, owner);
      include(owner, face.index);
      if (maker != null && maker != owner) include(maker, face.index);
    }
    return {names:names, owners:owners, byStep:byStep};
  }

  // Include generated tools when testing the inputs of an authored operation.
  static function uses(entry:FeatureEntry, input:Feature):Bool {
    return entry.outputFeature.dependencyFeatures().indexOf(input) >= 0
      || (entry.editableFeature != entry.outputFeature && entry.editableFeature.dependencyFeatures().indexOf(input) >= 0);
  }

  /** Stage a literal activation edit. The caller publishes only after successful regeneration. */
  public function toggleSource(id:String):Result<String, String> {
    final entry = entriesByBlockId.get(id);
    final block = blockById(id);
    if (entry == null || block == null) return Err("Assign a persistent feature ID first");
    final field = block.field("active");
    if (field != null && !field.expression.match(Boolean(_))) return Err("Edit the active expression in HXD");
    final feature = entry.outputFeature;
    if (feature.active) {
      for (other in entriesByPath)
        if (other.outputFeature.active && uses(other, feature)) return Err(other.label + " depends on " + entry.label);
    } else {
      for (other in entriesByPath)
        if (!other.outputFeature.active && uses(entry, other.outputFeature)) return Err("Restore " + other.label + " first");
    }
    return Ok((try hxd.setField(id, "active", feature.active ? "false" : "true")).source);
  }

  /** Follow the dragged feature's expression inputs or consumers once per gesture. */
  function relatedFields(block:Block, consumers:Bool):Map<Int, Bool> {
    final model = binding.model;
    final reverse = new Map<String, Array<String>>();
    final related = new Map<Int, Bool>();
    function mark(node:Block):Void {
      related.set(node.start, true);
      for (child in node.children) mark(child);
    }
    mark(block);
    final pending:Array<String> = [];
    for (key in model.evaluatedKeys().concat(model.reusedKeys())) {
      final owner = binding.owner(key);
      if (owner != null && related.exists(owner.start)) pending.push(key);
      if (consumers) for (ref in model.dependencies(key)) {
        final items = reverse.get(ref) ?? [];
        items.push(key);
        reverse.set(ref, items);
      }
    }
    final seen = new Map<String, Bool>();
    var cursor = 0;
    while (cursor < pending.length) {
      final key = pending[cursor++];
      if (seen.exists(key)) continue;
      seen.set(key, true);
      final owner = binding.owner(key);
      if (owner != null) related.set(owner.start, true);
      final edges = consumers ? (reverse.get(key) ?? []) : model.dependencies(key);
      for (ref in edges) pending.push(ref);
    }
    return related;
  }

  /** Transitive authored consumers, including geometry, generated tools and formula inputs. */
  public function affectedSteps(id:String):Array<String> {
    final result:Array<String> = [];
    final seen = new Map<String, Bool>();
    final queue = [id];
    seen.set(id, true);
    var cursor = 0;
    while (cursor < queue.length) {
      final key = queue[cursor++];
      final input = entriesByBlockId.get(key) ?? entriesByPath.get(key);
      final block = hxd.findBlock(key);
      if (input == null || block == null) continue;
      final fields = relatedFields(block, true);
      for (other in entriesByPath) {
        final next = other.blockId ?? other.path;
        if (seen.exists(next) || !other.outputFeature.active) continue;
        final node = hxd.findBlock(next);
        if (!uses(other, input.outputFeature) && (node == null || !containsRelated(node, fields))) continue;
        seen.set(next, true);
        result.push(next);
        queue.push(next);
      }
    }
    return result;
  }

  static function containsRelated(node:Block, fields:Map<Int, Bool>):Bool {
    if (fields.exists(node.start)) return true;
    for (child in node.children) if (containsRelated(child, fields)) return true;
    return false;
  }

  /** For each final index, null means reachable. A barrier also blocks every slot beyond it. */
  public function moveTargets(id:String):Array<Null<String>> {
    final steps = timeline();
    final index = steps.map(step -> step.id).indexOf(id);
    final moving = entriesByBlockId.get(id);
    final block = blockById(id);
    if (moving == null || block == null || index < 0)
      return [for (_ in steps) "Assign persistent feature IDs first"];
    final targets:Array<Null<String>> = [for (_ in steps) null];
    final body = part.body.find(item -> moving.bodyName == labelOf(item.header));
    var lastSolid = -1;
    var lastBodySolid = -1;
    for (i in 0...steps.length) {
      final entry = entriesByBlockId.get(steps[i].id) ?? entriesByPath.get(steps[i].id);
      if (entry == null || !entry.solid) continue;
      lastSolid = i;
      if (entry.bodyName == moving.bodyName) lastBodySolid = i;
    }
    for (direction in [-1, 1]) {
      final later = direction > 0;
      final fields = relatedFields(block, later);
      var reason:Null<String> = null;
      var i = index + direction;
      var previous = block.start;
      while (i >= 0 && i < steps.length) {
        if (reason == null) {
          final other = entriesByBlockId.get(steps[i].id);
          final node = blockById(steps[i].id);
          if (other == null || node == null) reason = "Assign persistent feature IDs first";
          else if (moving.bodyName != other.bodyName) reason = "Keep features within their body";
          else if ((node.start - previous) * direction <= 0) reason = "Source and evaluation order differ";
          else {
            final before = later ? moving : other;
            final after = later ? other : moving;
            if (uses(after, before.outputFeature) || containsRelated(node, fields)) reason = after.label + " depends on " + before.label;
            else if (uses(before, after.outputFeature)) reason = before.label + " depends on " + after.label;
            else if (moving.solid && other.solid && ((part.output == null && (index == lastSolid || i == lastSolid))
                || (body != null && body.output == null && (index == lastBodySolid || i == lastBodySolid))))
              reason = "Set an explicit output before changing the final solid";
            previous = node.start;
          }
        }
        targets[i] = reason;
        i += direction;
      }
    }
    return targets;
  }

  /** Stage one source edit for the whole drag, with no intermediate CAD rebuilds. */
  public function moveSource(id:String, destination:Int):Result<{source:String, order:Array<String>}, String> {
    final order = timeline().map(step -> step.id);
    final from = order.indexOf(id);
    if (from < 0 || destination < 0 || destination >= order.length) return Err("Unknown timeline position");
    final reason = moveTargets(id)[destination];
    if (reason != null) return Err(reason);
    order.splice(from, 1);
    order.insert(destination, id);
    final blocks:Array<Block> = [];
    final start = from < destination ? from : destination;
    final end = from > destination ? from : destination;
    for (i in start...(end + 1)) {
      final node = blockById(order[i]);
      if (node == null) return Err("Assign persistent feature IDs first");
      blocks.push(node);
    }
    return switch hxd.document.reorderSiblings(blocks) {
      case Ok(next): Ok({source:next.source, order:order});
      case Err(problem): Err(problem.describe(source));
    };
  }

  public function swapSource(first:String, second:String):Result<String, String> {
    final order = timeline().map(step -> step.id);
    final index = order.indexOf(first);
    if (index < 0 || index + 1 >= order.length || order[index + 1] != second) return Err("Choose adjacent features");
    return Ok((try moveSource(first, index + 1)).source);
  }

  /** A suppressed finishing operation exposes its base solid, never its tool or sketch. */
  static function visibleOutput(feature:Feature):Feature {
    var current = feature;
    while (!current.active) {
      if (current is BooleanFeature) current = cast(current, BooleanFeature).first;
      else if (current is PocketFeature) current = cast(current, PocketFeature).target;
      else if (current is FilletFeature) current = cast(current, FilletFeature).source;
      else if (current is LinearPatternFeature) current = cast(current, LinearPatternFeature).source;
      else if (current is PolarPatternFeature) current = cast(current, PolarPatternFeature).source;
      else if (current is ShellFeature) current = cast(current, ShellFeature).source;
      else if (current is DraftFeature) current = cast(current, DraftFeature).source;
      else if (current is MirrorFeature) current = cast(current, MirrorFeature).source;
      else if (current is ChamferFeature) current = cast(current, ChamferFeature).source;
      else throw new ParametricError("Cannot suppress the output without a base solid");
    }
    return current;
  }

  /** Parse a `.part.hxd` source string and compile it to a live `cadkit.parametric.Document`. */
  public static function parse(source:String, ?schema:Schema, ?context:Context, ?onFailure:String->Void):Result<DocumentHxd, String> {
    final resolvedContext = context ?? Units.metricMm();
    final doc = schema == null
      ? try DocumentHxdSchema.open(source, resolvedContext)
      : try HxdDocument.open<HxdPart>(source, schema, resolvedContext);
    return buildFresh(doc, onFailure);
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

  /** Evaluate only the replacement pick's producer and its dependencies. The consumer may be broken. */
  @:allow(cadkit.parametric.HxdReferenceRepair)
  static function repairSupport(hxd:HxdDocument<HxdPart>, producer:String):Result<DocumentHxd, String>
    return buildFresh(hxd, null, producer);

  static function buildFresh(hxd:HxdDocument<HxdPart>, ?onFailure:String->Void, ?producer:String):Result<DocumentHxd, String> {
    final compiled = try compile(hxd.binding, onFailure, producer);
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

  /** The editable drilling tool, including cuts whose displayed feature is a boolean. */
  public function holeByBlockId(id:String):Null<HoleFeature> {
    final entry = entriesByBlockId.get(id);
    return entry != null && entry.editableFeature is HoleFeature ? cast entry.editableFeature : null;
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
      final result = projectIncremental(evaluator);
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

  function applyIncrementalRecompute(nextHxd:HxdDocument<HxdPart>,
      proj:ProjectionResult):Result<DocumentHxd, String> {
    final evaluator = nextHxd.model;
    final transaction = document.beginTransaction();
    try {
      for (path in proj.dirtyPaths) {
        final entry = entriesByPath.get(path);
        if (entry == null) continue;
        applyDirtyFeatureParameters(entry, evaluator, mmPerUnit);
      }
      document.recompute();
      checkSolidOperations(entriesByPath);
      transaction.commit();
      return Ok(new DocumentHxd(nextHxd, {
        document: document,
        hasProjections: hasProjections,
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

  function projectIncremental(evaluator:Evaluator):ProjectionResult {
    final evaluated = evaluator.evaluatedKeys();
    final dirtyFieldsByPath = new Map<String, Map<String, Bool>>();
    // A changed solid can make a selector ambiguous. Resolve against the new
    // shape just as opening the edited file would, before publishing it.
    var canApplyInPlace = !hasProjections;
    for (key in evaluated) {
      final dot = key.lastIndexOf(".");
      if (dot <= 0) {
        canApplyInPlace = false;
        continue;
      }
      final prefix = key.substring(0, dot);
      final fieldName = key.substring(dot + 1);
      var fieldSet = dirtyFieldsByPath.get(prefix);
      if (fieldSet == null) {
        fieldSet = new Map<String, Bool>();
        dirtyFieldsByPath.set(prefix, fieldSet);
      }
      fieldSet.set(fieldName, true);

      if (prefix.startsWith("param.")) continue;
      final entry = entriesByPath.get(prefix);
      if (entry == null || !isEditableParameterField(entry.kind, fieldName)) {
        canApplyInPlace = false;
      }
    }

    final dirtyPaths:Array<String> = [];
    final dirtyBlockIds:Array<String> = [];
    for (prefix in dirtyFieldsByPath.keys()) {
      final entry = entriesByPath.get(prefix);
      if (entry == null) continue;
      dirtyPaths.push(prefix);
      final id = entry.blockId;
      if (id != null) dirtyBlockIds.push(id);
    }

    if (!canApplyInPlace) {
      return {
        canApplyInPlace: false,
        dirtyPaths: dirtyPaths,
        dirtyBlockIds: dirtyBlockIds,
        projected: null
      };
    }

    final projected = projectPartStruct(binding.value, evaluator, dirtyFieldsByPath);
    return {
      canApplyInPlace: projected != null,
      dirtyPaths: dirtyPaths,
      dirtyBlockIds: dirtyBlockIds,
      projected: projected
    };
  }

  static function isEditableParameterField(kind:String, fieldName:String):Bool {
    return switch kind {
      case "block": fieldName == "x" || fieldName == "y" || fieldName == "z";
      case "sketch": fieldName == "width" || fieldName == "height" || fieldName == "radius";
      case "cylinder": fieldName == "radius" || fieldName == "from" || fieldName == "to";
      case "extrude": fieldName == "amount";
      case "revolve": fieldName == "angle" || fieldName == "origin_x" || fieldName == "origin_y"
        || fieldName == "origin_z";
      case "hole": fieldName == "x" || fieldName == "y" || fieldName == "diameter" || fieldName == "depth"
        || fieldName == "recess_diameter" || fieldName == "recess_depth" || fieldName == "included_angle";
      case "fillet": fieldName == "radius";
      case "chamfer": fieldName == "distance";
      default: false;
    };
  }

  static function applyDirtyFeatureParameters(entry:FeatureEntry, evaluator:Evaluator, mmPerUnit:Float):Void {
    final prefix = entry.path;
    final feature = entry.editableFeature;
    switch entry.kind {
      case "block":
        final blockFeature:BlockFeature = cast feature;
        blockFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        blockFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        blockFeature.z.set(requireLength(evaluator, prefix + ".z", mmPerUnit));
      case "sketch":
        final sketchFeature:SketchFeature = cast feature;
        sketchFeature.width.set(requireLength(evaluator, prefix + ".width", mmPerUnit));
        sketchFeature.height.set(requireLength(evaluator, prefix + ".height", mmPerUnit));
        final radiusParam = sketchFeature.radius;
        if (radiusParam != null) radiusParam.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "cylinder":
        final cylFeature:CylinderAlongFeature = cast feature;
        cylFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
        cylFeature.from.set(requireLength(evaluator, prefix + ".from", mmPerUnit));
        cylFeature.to.set(requireLength(evaluator, prefix + ".to", mmPerUnit));
      case "extrude":
        final amt = feature is PocketFeature ? cast(feature, PocketFeature).depth : cast(feature, ExtrudeFeature).amount;
        if (amt != null) amt.set(requireLength(evaluator, prefix + ".amount", mmPerUnit));
      case "revolve":
        final revFeature:RevolveFeature = cast feature;
        revFeature.angle.set(requireAngle(evaluator, prefix + ".angle"));
        revFeature.originX.set(requireLength(evaluator, prefix + ".origin_x", mmPerUnit));
        revFeature.originY.set(requireLength(evaluator, prefix + ".origin_y", mmPerUnit));
        revFeature.originZ.set(requireLength(evaluator, prefix + ".origin_z", mmPerUnit));
      case "hole":
        final holeFeature:HoleFeature = cast feature;
        holeFeature.x.set(requireLength(evaluator, prefix + ".x", mmPerUnit));
        holeFeature.y.set(requireLength(evaluator, prefix + ".y", mmPerUnit));
        holeFeature.diameter.set(requireLength(evaluator, prefix + ".diameter", mmPerUnit));
        holeFeature.depth.set(requireLength(evaluator, prefix + ".depth", mmPerUnit));
        holeFeature.recessDiameter.set(requireLength(evaluator, prefix + ".recess_diameter", mmPerUnit));
        holeFeature.recessDepth.set(requireLength(evaluator, prefix + ".recess_depth", mmPerUnit));
        holeFeature.includedAngle.set(requireAngle(evaluator, prefix + ".included_angle"));
      case "fillet":
        final filletFeature:FilletFeature = cast feature;
        filletFeature.radius.set(requireLength(evaluator, prefix + ".radius", mmPerUnit));
      case "chamfer":
        final chamferFeature:ChamferFeature = cast feature;
        chamferFeature.distance.set(requireLength(evaluator, prefix + ".distance", mmPerUnit));
      default:
    }
  }

  static function projectPartStruct(prev:HxdPart,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):Null<HxdPart> {
    try {
      return new HxdPart(prev.header,
        prev.length_unit,
        prev.output,
        prev.material,
        prev.description,
        [for (p in prev.param) projectParam(p, evaluator, dirty)],
        [for (b in prev.body) projectBody(b, evaluator, dirty)],
        [for (s in prev.sketch) projectSketch(s, evaluator, dirty)],
        prev.constrained,
        prev.profile,
        [for (b in prev.block) projectBlock(b, evaluator, dirty)],
        [for (c in prev.cylinder) projectCylinder(c, evaluator, dirty)],
        [for (e in prev.extrude) projectExtrude(e, evaluator, dirty)],
        [for (r in prev.revolve) projectRevolve(r, evaluator, dirty)],
        [for (h in prev.hole) projectHole(h, evaluator, dirty)],
        [for (f in prev.fillet) projectFillet(f, evaluator, dirty)],
        [for (c in prev.chamfer) projectChamfer(c, evaluator, dirty)],
        prev.boolean, prev.linearPattern, prev.circularPattern, prev.mirror, prev.shell, prev.draft, prev.sweep, prev.loft);
    } catch (_:Exception) {
      return null;
    }
  }

  static function projectBody(prev:HxdPartBody,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartBody {
    return new HxdPartBody(prev.header,
      prev.output,
      prev.active,
      [for (s in prev.sketch) projectSketch(s, evaluator, dirty)],
      prev.constrained,
      prev.profile,
      [for (b in prev.block) projectBlock(b, evaluator, dirty)],
      [for (c in prev.cylinder) projectCylinder(c, evaluator, dirty)],
      [for (e in prev.extrude) projectExtrude(e, evaluator, dirty)],
      [for (r in prev.revolve) projectRevolve(r, evaluator, dirty)],
      [for (h in prev.hole) projectHole(h, evaluator, dirty)],
      [for (f in prev.fillet) projectFillet(f, evaluator, dirty)],
      [for (c in prev.chamfer) projectChamfer(c, evaluator, dirty)],
      prev.boolean, prev.linearPattern, prev.circularPattern, prev.mirror, prev.shell, prev.draft, prev.sweep, prev.loft);
  }

  static function projectParam(prev:HxdPartParam,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartParam {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartParam(prev.header,
      prev.value == null ? null : readJsonValue(evaluator, prefix + ".value"),
      prev.number == null ? null : readFloat(evaluator, prefix + ".number"),
      prev.description);
  }

  static function projectSketch(prev:HxdPartSketch,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartSketch {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartSketch(prev.header,
      prev.profile,
      requireMillimetres(evaluator, prefix + ".width"),
      requireMillimetres(evaluator, prefix + ".height"),
      requireMillimetres(evaluator, prefix + ".radius"),
      prev.plane,
      prev.x,
      prev.y,
      prev.z,
      prev.active);
  }

  static function projectBlock(prev:HxdPartBlock,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartBlock {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartBlock(prev.header,
      requireMillimetres(evaluator, prefix + ".x"),
      requireMillimetres(evaluator, prefix + ".y"),
      requireMillimetres(evaluator, prefix + ".z"),
      prev.align,
      prev.active);
  }

  static function projectCylinder(prev:HxdPartCylinder,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartCylinder {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartCylinder(prev.header,
      requireMillimetres(evaluator, prefix + ".radius"),
      requireMillimetres(evaluator, prefix + ".from"),
      requireMillimetres(evaluator, prefix + ".to"),
      prev.origin_x,
      prev.origin_y,
      prev.origin_z,
      prev.axis,
      prev.active);
  }

  static function projectExtrude(prev:HxdPartExtrude,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartExtrude {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartExtrude(prev.header,
      prev.operation,
      prev.source,
      requireMillimetres(evaluator, prefix + ".amount"),
      prev.direction,
      prev.reversed,
      prev.symmetric,
      prev.active);
  }

  static function projectRevolve(prev:HxdPartRevolve,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartRevolve {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartRevolve(prev.header,
      prev.source,
      requireRadians(evaluator, prefix + ".angle"),
      requireMillimetres(evaluator, prefix + ".origin_x"),
      requireMillimetres(evaluator, prefix + ".origin_y"),
      requireMillimetres(evaluator, prefix + ".origin_z"),
      prev.axis,
      prev.active);
  }

  static function projectHole(prev:HxdPartHole,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartHole {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartHole(prev.header,
      prev.target,
      prev.style,
      prev.mode,
      requireMillimetres(evaluator, prefix + ".x"),
      requireMillimetres(evaluator, prefix + ".y"),
      requireMillimetres(evaluator, prefix + ".diameter"),
      requireMillimetres(evaluator, prefix + ".depth"),
      requireMillimetres(evaluator, prefix + ".recess_diameter"),
      requireMillimetres(evaluator, prefix + ".recess_depth"),
      requireRadians(evaluator, prefix + ".included_angle"),
      prev.face_axis,
      prev.face_position,
      prev.face_name,
      prev.cut,
      prev.active);
  }

  static function projectFillet(prev:HxdPartFillet,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartFillet {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartFillet(prev.header,
      prev.source,
      requireMillimetres(evaluator, prefix + ".radius"),
      prev.edge_geometry,
      prev.edge_name,
      prev.edge_parallel,
      prev.edge_position,
      prev.edge_axis,
      prev.expected_count,
      prev.active,
      prev.edge);
  }

  static function projectChamfer(prev:HxdPartChamfer,
      evaluator:Evaluator,
      dirty:Map<String, Map<String, Bool>>):HxdPartChamfer {
    final prefix = headerPath(prev.header);
    if (!dirty.exists(prefix)) return prev;
    return new HxdPartChamfer(prev.header,
      prev.source,
      requireMillimetres(evaluator, prefix + ".distance"),
      prev.edge_geometry,
      prev.edge_name,
      prev.edge_parallel,
      prev.edge_position,
      prev.edge_axis,
      prev.expected_count,
      prev.active,
      prev.edge);
  }

  static function compile(binding:Binding<HxdPart>, ?onFailure:String->Void, ?producer:String):Result<CompileOutput, String> {
    final part = binding.value;
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(part.length_unit);
    } catch (error:Exception) {
      return Err('part "${labelOf(part.header)}" invalid length_unit "${part.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;

    // Index all typed feature structs by their 2-segment block path so we can compile
    // in exact source authoring order (walking binding.document.roots[0].children).
    final sketches = new Map<String, HxdPartSketch>();
    final constrained = new Map<String, HxdPartConstrained>();
    final profiles = new Map<String, HxdPartProfile>();
    final blocks = new Map<String, HxdPartBlock>();
    final cylinders = new Map<String, HxdPartCylinder>();
    final extrudes = new Map<String, HxdPartExtrude>();
    final revolves = new Map<String, HxdPartRevolve>();
    final holes = new Map<String, HxdPartHole>();
    final fillets = new Map<String, HxdPartFillet>();
    final chamfers = new Map<String, HxdPartChamfer>();
    final booleans = new Map<String, HxdPartBoolean>();
    final lines = new Map<String, HxdPartLinearPattern>();
    final circles = new Map<String, HxdPartCircularPattern>();
    final mirrors = new Map<String, HxdPartMirror>();
    final shells = new Map<String, HxdPartShell>();
    final drafts = new Map<String, HxdPartDraft>();
    final sweeps = new Map<String, HxdPartSweep>();
    final lofts = new Map<String, HxdPartLoft>();
    final bodies = new Map<String, HxdPartBody>();

    function indexFeatures(s:Array<HxdPartSketch>,
        cs:Array<HxdPartConstrained>,
        p:Array<HxdPartProfile>,
        b:Array<HxdPartBlock>,
        c:Array<HxdPartCylinder>,
        e:Array<HxdPartExtrude>,
        r:Array<HxdPartRevolve>,
        h:Array<HxdPartHole>,
        f:Array<HxdPartFillet>,
        ch:Array<HxdPartChamfer>,
        bo:Array<HxdPartBoolean>, linear:Array<HxdPartLinearPattern>,
        circular:Array<HxdPartCircularPattern>, reflected:Array<HxdPartMirror>,
        shell:Array<HxdPartShell>, draft:Array<HxdPartDraft>,
        sweep:Array<HxdPartSweep>, loft:Array<HxdPartLoft>):Void {
      for (item in sweep) sweeps.set(headerPath(item.header), item);
      for (item in loft) lofts.set(headerPath(item.header), item);
      for (item in shell) shells.set(headerPath(item.header), item);
      for (item in draft) drafts.set(headerPath(item.header), item);
      for (item in linear) lines.set(headerPath(item.header), item);
      for (item in circular) circles.set(headerPath(item.header), item);
      for (item in reflected) mirrors.set(headerPath(item.header), item);
      for (item in s) sketches.set(headerPath(item.header), item);
      for (item in cs) constrained.set(headerPath(item.header), item);
      for (item in p) profiles.set(headerPath(item.header), item);
      for (item in b) blocks.set(headerPath(item.header), item);
      for (item in c) cylinders.set(headerPath(item.header), item);
      for (item in e) extrudes.set(headerPath(item.header), item);
      for (item in r) revolves.set(headerPath(item.header), item);
      for (item in h) holes.set(headerPath(item.header), item);
      for (item in f) fillets.set(headerPath(item.header), item);
      for (item in ch) chamfers.set(headerPath(item.header), item);
      for (item in bo) booleans.set(headerPath(item.header), item);
    }

    indexFeatures(part.sketch,
      part.constrained,
      part.profile,
      part.block,
      part.cylinder,
      part.extrude,
      part.revolve,
      part.hole,
      part.fillet,
      part.chamfer,
      part.boolean, part.linearPattern, part.circularPattern, part.mirror, part.shell, part.draft, part.sweep, part.loft);
    for (body in part.body) {
      bodies.set(headerPath(body.header), body);
      indexFeatures(body.sketch,
        body.constrained,
        body.profile,
        body.block,
        body.cylinder,
        body.extrude,
        body.revolve,
        body.hole,
        body.fillet,
        body.chamfer,
        body.boolean, body.linearPattern, body.circularPattern, body.mirror, body.shell, body.draft, body.sweep, body.loft);
    }

    final cadDoc = new Document(null, true, part.length_unit);
    final entriesByPath = new Map<String, FeatureEntry>();
    final entriesByBlockId = new Map<String, FeatureEntry>();
    final featureLookup = new Map<String, Feature>();
    final elementsByBodyId = new Map<String, Element>();
    var lastSolidFeature:Null<Feature> = null;
    final projectedSketches:Array<ConstrainedSketchFeature> = [];

    // Collect every authored feature block with its enclosing body label so we can resolve
    // feature dependencies topologically (e.g. after StructureTransaction.Move appends a block).
    final nodesInOrder:Array<{node:Block, path:String, bodyName:Null<String>}> = [];
    final nodeLookup = new Map<String, {node:Block, path:String, bodyName:Null<String>}>();
    final bodyNodes:Array<{block:Block, body:HxdPartBody, featurePaths:Array<String>}> = [];

    function registerNode(node:Block, bodyName:Null<String>):Void {
      final path = HxdPath.blockPath(node);
      final rec = {node: node, path: path, bodyName: bodyName};
      nodesInOrder.push(rec);
      final label = node.labels.length > 0 ? node.labels[0] : (node.id ?? node.kind);
      nodeLookup.set(label, rec);
      nodeLookup.set(HxdPath.slug(label), rec);
      nodeLookup.set(path, rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
    }

    final rootBlock = binding.document.roots[0];
    for (child in rootBlock.children) {
      if (child.kind == "param") continue;
      if (child.kind == "body") {
        final bodyPath = HxdPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null) return Err('Missing bound body at $bodyPath');
        final bodyLabel = labelOf(bodyData.header);
        final featurePaths:Array<String> = [];
        for (featNode in child.children) {
          registerNode(featNode, bodyLabel);
          featurePaths.push(HxdPath.blockPath(featNode));
        }
        bodyNodes.push({block: child, body: bodyData, featurePaths: featurePaths});
        continue;
      }
      registerNode(child, null);
    }

    final visiting = new Map<String, Bool>();
    final compiledSolids = new Map<String, Bool>();
    var building:Null<String> = null;

    try {
      var compileRecord:({node: Block, path: String, bodyName: Null<String>}) -> Void = _ -> {};
      function compileByRef(key:String, owner:String):Feature {
        final existing = featureLookup.get(key) ?? featureLookup.get(HxdPath.slug(key));
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key) ?? nodeLookup.get(HxdPath.slug(key));
        if (targetRec == null) throw new ParametricError('Unknown feature reference "$key" in $owner');
        compileRecord(targetRec);
        return resolveFeature(featureLookup, key, owner);
      }

      function profileInput(key:String, owner:String):Feature {
        final source = compileByRef(key, owner);
        if (!(source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature))
          throw new ParametricError('$owner requires a sketch or profile');
        return source;
      }

      function solidInput(key:String, owner:String):Feature {
        final source = compileByRef(key, owner);
        if (source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature)
          throw new ParametricError('$owner requires a solid source');
        return source;
      }

      compileRecord = function(rec:{node:Block, path:String, bodyName:Null<String>}):Void {
        if (entriesByPath.exists(rec.path)) return;
        if (visiting.exists(rec.path)) throw new ParametricError('Cyclic feature dependency involving ${rec.path}');
        visiting.set(rec.path, true);
        final previous = building;
        building = rec.node.id ?? rec.path;
        final node = rec.node;
        final path = rec.path;
        final bodyName = rec.bodyName;
        final built:Null<{
          final header:BlockHeader;
          final outputFeature:Feature;
          final editableFeature:Feature;
          final isActive:Bool;
          final isSolid:Bool;
        }> = switch node.kind {
          case "sketch":
            final data = sketches.get(path);
            if (data == null) throw new ParametricError('Missing bound sketch at $path');
            final plane = resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit,
              data.z.value / mmPerUnit);
            final feat = cadDoc.add(new SketchFeature(data.profile,
              data.width.value / mmPerUnit,
              data.height.value / mmPerUnit,
              plane,
              data.radius.value / mmPerUnit));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:false
            };
          case "constrained":
            final data = constrained.get(path);
            if (data == null) throw new ParametricError('Missing bound constrained sketch at $path');
            final support = data.support;
            final axis = data.face_axis;
            if (support == null && (axis != null || data.face_name != null || node.field("face_position") != null))
              throw new ParametricError("A face selector requires a sketch support");
            if (support != null && (axis == null || node.field("plane") != null || node.field("x") != null
                || node.field("y") != null || node.field("z") != null))
              throw new ParametricError("An attached sketch requires face_axis and cannot specify a fixed plane or origin");
            final attachment = if (support != null && axis != null) {
              final normal = resolveVector(axis, 'constrained "$path" face_axis');
              final source = compileByRef(support, 'constrained "$path" support');
              final recipe = HxdFaceSupport.recipe(normal, data.face_name, data.face_position, node.field("face_position") != null);
              {source:source, recipe:recipe, x:cadkit.sketch.FaceWorkplane.xForNormal(normal)};
            } else null;
            final projections = [for (p in data.projectEdge) {
              final key = p.header.id ?? throw new ParametricError("Missing persistent ID on projectEdge");
              final source = compileByRef(p.source, 'projectEdge #$key');
              final recipe = buildEdgeSelection(p.edge_geometry, p.edge_name, p.edge_parallel, p.edge_position,
                p.edge_axis, 1, 'projectEdge #$key') ?? throw new ParametricError('Missing selector for projectEdge #$key');
              {key:key, source:source, recipe:recipe};
            }];
            if (attachment != null || projections.length > 0) cadDoc.recompute();
            final plane = attachment == null
              ? resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : cadkit.sketch.FaceWorkplane.resolve(attachment.source.currentShape()
                  ?? throw new ParametricError("Sketch support has no solid"), attachment.recipe, attachment.x, 0, false, new EvaluationContext(cadDoc));
            final feat = cadDoc.add(HxdSketch.build(data, plane, part.length_unit, projections, attachment));
            if (projections.length > 0) projectedSketches.push(feat);
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:false
            };
          case "profile":
            final data = profiles.get(path);
            if (data == null) throw new ParametricError('Missing bound profile at $path');
            if (data.vertex.length < 3)
              throw new ParametricError('profile "${labelOf(data.header)}" requires at least 3 vertex blocks');
            final plane = resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit,
              data.z.value / mmPerUnit);
            final edges:Array<ProfileEdge> = [];
            for (i in 0...data.vertex.length) {
              final cur = data.vertex[i];
              final nxt = data.vertex[(i + 1) % data.vertex.length];
              final from = new Vector(cur.u.value / mmPerUnit, cur.v.value / mmPerUnit, 0);
              final to = new Vector(nxt.u.value / mmPerUnit, nxt.v.value / mmPerUnit, 0);
              edges.push(ProfileEdge.Named(HxdPath.slug(labelOf(cur.header)),
                ProfileEdge.Straight(from, to)));
            }
            final feat = cadDoc.add(new ProfileFeature(edges, plane));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:false
            };
          case "block":
            final data = blocks.get(path);
            if (data == null) throw new ParametricError('Missing bound block at $path');
            final feat = cadDoc.add(new BlockFeature(data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.z.value / mmPerUnit,
              data.align));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "cylinder":
            final data = cylinders.get(path);
            if (data == null) throw new ParametricError('Missing bound cylinder at $path');
            final axis = resolveVector(data.axis, 'cylinder "${labelOf(data.header)}" axis');
            final origin = new Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit);
            final feat = cadDoc.add(new CylinderAlongFeature(origin,
              axis,
              data.radius.value / mmPerUnit,
              data.from.value / mmPerUnit,
              data.to.value / mmPerUnit));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "extrude":
            final data = extrudes.get(path);
            if (data == null) throw new ParametricError('Missing bound extrude at $path');
            final src = compileByRef(data.source, 'extrude "${labelOf(data.header)}" source');
            final amount = data.amount.value / mmPerUnit;
            final extrusion:{editable:Feature, output:Feature} = switch data.operation {
              case "new":
                final dir = resolveVector(data.direction, 'extrude "${labelOf(data.header)}" direction');
                final solid = cadDoc.add(ExtrudeFeature.along(src, amount, dir, data.reversed, data.symmetric));
                {editable:solid, output:solid};
              case "pad", "pocket":
                if (!(src is ConstrainedSketchFeature)) throw new ParametricError("Choose a sketch on a solid face");
                final sketch:ConstrainedSketchFeature = cast src;
                final target = sketch.support ?? throw new ParametricError("Pad and pocket require a face sketch");
                if (node.field("direction") != null || data.reversed || data.symmetric)
                  throw new ParametricError("Pad and pocket use the supporting face normal");
                if (data.operation == "pad") {
                  final tool = cadDoc.add(ExtrudeFeature.along(src, amount, sketch.workplane().normal));
                  final joined = cadDoc.add(new BooleanFeature(target, tool, BooleanOperation.Fuse));
                  {editable:tool, output:joined};
                } else {
                  final cut = cadDoc.add(PocketFeature.blind(target, sketch, amount));
                  {editable:cut, output:cut};
                }
              case other: throw new ParametricError('Unknown extrusion operation "$other"');
            };
            {
              header:data.header, outputFeature:extrusion.output, editableFeature:extrusion.editable, isActive:data.active, isSolid:true
            };
          case "revolve":
            final data = revolves.get(path);
            if (data == null) throw new ParametricError('Missing bound revolve at $path');
            final src = compileByRef(data.source, 'revolve "${labelOf(data.header)}" source');
            final axis = resolveVector(data.axis, 'revolve "${labelOf(data.header)}" axis');
            final feat = cadDoc.add(new RevolveFeature(src,
              data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit,
              axis.x,
              axis.y,
              axis.z,
              data.angle.value));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "hole":
            final data = holes.get(path);
            if (data == null) throw new ParametricError('Missing bound hole at $path');
            final target = compileByRef(data.target, 'hole "${labelOf(data.header)}" target');
            final faceAxis = resolveVector(data.face_axis, 'hole "${labelOf(data.header)}" face_axis');
            final xDir = holeXDirection(faceAxis);
            final faceSel = HxdFaceSupport.recipe(faceAxis, data.face_name, data.face_position, node.field("face_position") != null);
            final holeTool = cadDoc.add(new HoleFeature(target,
              faceSel,
              xDir,
              data.style,
              data.mode,
              data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.diameter.value / mmPerUnit,
              data.depth.value / mmPerUnit,
              data.recess_diameter.value / mmPerUnit,
              data.recess_depth.value / mmPerUnit,
              0.0,
              false,
              data.included_angle.value));
            holeTool.label = labelOf(data.header) + (data.cut ? ".tool" : "");
            if (bodyName != null) holeTool.group = bodyName;
            final outFeat:Feature = data.cut
              ? cadDoc.add(new BooleanFeature(target, holeTool, BooleanOperation.Cut))
              : holeTool;
            {
              header:data.header, outputFeature:outFeat, editableFeature:holeTool, isActive:data.active, isSolid:true
            };
          case "fillet":
            final data = fillets.get(path);
            if (data == null) throw new ParametricError('Missing bound fillet at $path');
            final src = compileByRef(data.source, 'fillet "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_name,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'fillet "${labelOf(data.header)}"', data.edge);
            final feat = cadDoc.add(new FilletFeature(src, data.radius.value / mmPerUnit, null, null, sel));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "chamfer":
            final data = chamfers.get(path);
            if (data == null) throw new ParametricError('Missing bound chamfer at $path');
            final src = compileByRef(data.source, 'chamfer "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_name,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'chamfer "${labelOf(data.header)}"', data.edge);
            final feat = cadDoc.add(new ChamferFeature(src, data.distance.value / mmPerUnit, null, null, sel));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "linearPattern":
            final data = lines.get(path) ?? throw new ParametricError('Missing linear pattern at $path');
            final source = solidInput(data.source, path);
            if (data.count < 2) throw new ParametricError("Choose at least two instances");
            final feat = cadDoc.add(new LinearPatternFeature(source, data.count, data.spacing.value / mmPerUnit,
              resolveVector(data.direction, "pattern direction")));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "circularPattern":
            final data = circles.get(path) ?? throw new ParametricError('Missing circular pattern at $path');
            final source = solidInput(data.source, path);
            if (data.count < 2) throw new ParametricError("Choose at least two instances");
            if (data.span.value == 0 || Math.abs(data.span.value) > 2 * Math.PI)
              throw new ParametricError("Choose a nonzero span up to 360°");
            final axis = resolveVector(data.axis, "pattern axis");
            final radial = data.radial == null ? (Math.abs(axis.x) > 0.999 ? Vector.Y() : Vector.X())
              : resolveVector(data.radial, "pattern radial direction");
            final feat = cadDoc.add(new PolarPatternFeature(source, data.count, data.radius.value / mmPerUnit,
              data.span.value, new Vector(), axis, radial, data.orient, data.start.value));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "sweep":
            final data = sweeps.get(path) ?? throw new ParametricError('Missing sweep at $path');
            final profile = profileInput(data.profile, path);
            final edge = data.edge_name == null ? null : HxdEdgeSelector.recipe(data.edge_name, data.edge_geometry ?? "any");
            if (edge == null && data.edge_geometry != null) throw new ParametricError("Choose a named path edge");
            final spine = edge == null ? profileInput(data.path, path) : solidInput(data.path, path);
            if (profile == spine) throw new ParametricError("Choose a different path and profile");
            final feat = cadDoc.add(new SweepFeature(profile, spine, edge));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "loft":
            final data = lofts.get(path) ?? throw new ParametricError('Missing loft at $path');
            final sections:Array<Feature> = [];
            for (key in data.sections) {
              final section = profileInput(key, path);
              if (sections.contains(section)) throw new ParametricError("Each loft section must be distinct");
              sections.push(section);
            }
            final feat = cadDoc.add(new LoftFeature(sections, data.ruled));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "shell":
            final data = shells.get(path) ?? throw new ParametricError('Missing shell at $path');
            final source = solidInput(data.source, path);
            final selection = HxdFaceSupport.recipe(resolveVector(data.face_axis, "opening normal"), data.face_name, "all", false);
            final feat = cadDoc.add(new ShellFeature(source, data.thickness.value / mmPerUnit, selection));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "draft":
            final data = drafts.get(path) ?? throw new ParametricError('Missing draft at $path');
            final source = solidInput(data.source, path);
            final selection = HxdFaceSupport.recipe(resolveVector(data.face_axis, "wall normal"), data.face_name, "all", false);
            final feat = cadDoc.add(new DraftFeature(source, selection, resolveVector(data.pull, "pull direction"),
              data.offset.value / mmPerUnit, data.angle.value));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "mirror":
            final data = mirrors.get(path) ?? throw new ParametricError('Missing mirror at $path');
            final source = solidInput(data.source, path);
            final normal = resolveVector(data.normal, "mirror normal");
            final feat = cadDoc.add(new MirrorFeature(source, normal.scale(data.offset.value / mmPerUnit), normal, data.mode));
            {header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true};
          case "boolean":
            final data = booleans.get(path);
            if (data == null) throw new ParametricError('Missing bound boolean at $path');
            final first = compileByRef(data.first, 'boolean "${labelOf(data.header)}" first');
            final second = compileByRef(data.second, 'boolean "${labelOf(data.header)}" second');
            final op = switch data.operation {
              case "fuse": BooleanOperation.Fuse;
              case "cut": BooleanOperation.Cut;
              case "common": BooleanOperation.Common;
              case other: throw new ParametricError('boolean "${labelOf(data.header)}" unknown operation "$other"');
            };
            final feat = cadDoc.add(new BooleanFeature(first, second, op));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          default:
            null;
        };

        building = previous;
        visiting.remove(rec.path);
        if (built == null) return;
        final header = built.header;
        final outputFeature = built.outputFeature;
        final editableFeature = built.editableFeature;
        final isActive = built.isActive;
        final isSolid = built.isSolid;
        final label = labelOf(header);
        // Use the authored ID even when dependency order or the display label changes.
        final stableId = header.id;
        if (stableId != null) {
          cadDoc.nameFeature(outputFeature, "hxd-" + stableId);
          if (editableFeature != outputFeature) cadDoc.nameFeature(editableFeature, "hxd-" + stableId + "-tool");
        }
        outputFeature.label = label;
        if (bodyName != null) outputFeature.group = bodyName;
        if (!isActive) {
          // Hydrating a snapshot has no live edit transaction or undo entry.
          editableFeature.restoreActive(false);
          if (outputFeature != editableFeature) outputFeature.restoreActive(false);
        }

        final entry:FeatureEntry = {
          kind: node.kind,
          path: path,
          blockId: header.id,
          label: label,
          outputFeature: outputFeature,
          editableFeature: editableFeature,
          solid: isSolid,
          bodyName: bodyName
        };
        entriesByPath.set(path, entry);
        final id = header.id;
        if (id != null) entriesByBlockId.set(id, entry);
        indexFeature(featureLookup, header, path, outputFeature);
        if (isSolid) {
          compiledSolids.set(path, true);
          lastSolidFeature = outputFeature;
        }
      };

      if (producer == null) for (rec in nodesInOrder) compileRecord(rec);
      else cadDoc.setOutput(visibleOutput(compileByRef(producer, "reference repair")));

      if (producer == null) for (bodyInfo in bodyNodes) {
        final bodyData = bodyInfo.body;
        if (!bodyData.active) continue;
        final bodyLabel = labelOf(bodyData.header);
        var lastBodySolid:Null<Feature> = null;
        for (featPath in bodyInfo.featurePaths) {
          if (compiledSolids.exists(featPath)) {
            final entry = entriesByPath.get(featPath);
            if (entry != null) lastBodySolid = entry.outputFeature;
          }
        }
        final bodyOutName = bodyData.output;
        final bodyOut = bodyOutName != null
          ? resolveFeature(featureLookup, bodyOutName, 'body "$bodyLabel" output')
          : lastBodySolid;
        if (bodyOut != null) {
          final element = cadDoc.createElement(bodyLabel, visibleOutput(bodyOut));
          final bodyId = bodyData.header.id;
          if (bodyId != null) elementsByBodyId.set(bodyId, element);
        }
      }

      final explicitOutput = part.output;
      if (producer == null && explicitOutput != null) {
        cadDoc.setOutput(visibleOutput(resolveFeature(featureLookup, explicitOutput, 'part "${labelOf(part.header)}" output')));
      } else if (producer == null && lastSolidFeature != null) {
        cadDoc.setOutput(visibleOutput(lastSolidFeature));
      }

      cadDoc.recompute();
      checkSolidOperations(entriesByPath, id -> building = id);
      building = null;
      for (sketch in projectedSketches)
        for (edge in sketch.externals())
          if (edge.state == "dangling") {
            for (entry in entriesByPath) if (entry.outputFeature == sketch) building = entry.blockId ?? entry.path;
            throw new ParametricError('projectEdge #${edge.id}: ${edge.message}');
          }
      return Ok({
        document: cadDoc,
        hasProjections: projectedSketches.length > 0,
        mmPerUnit: mmPerUnit,
        entriesByPath: entriesByPath,
        entriesByBlockId: entriesByBlockId,
        elementsByBodyId: elementsByBodyId
      });
    } catch (error:Exception) {
      if (error is RecomputeError) {
        final failed = cast(error, RecomputeError).feature.toInt();
        for (entry in entriesByPath)
          if (entry.outputFeature.id.toInt() == failed || entry.editableFeature.id.toInt() == failed)
            building = entry.blockId ?? entry.path;
      }
      if (!cadDoc.isClosed()) cadDoc.close();
      final owner = building;
      if (onFailure != null && owner != null) onFailure(owner);
      return Err(error.message);
    }
  }

  /** A successful kernel operation can still miss the body or create a detached solid. */
  static function checkSolidOperations(entries:Map<String, FeatureEntry>, ?checking:String->Void):Void {
    for (entry in entries) {
      final feature = entry.outputFeature;
      if (feature.active && (entry.kind == "loft" || entry.kind == "sweep")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw new ParametricError("Missing profile operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) != 1 || !(result.volume() > 0))
          throw new ParametricError("Profiles must produce one solid");
      }
      final hole = entry.kind == "hole";
      if ((!hole && entry.kind != "extrude") || !feature.active) continue;
      final pocket = feature is PocketFeature;
      if (!pocket && !(feature is BooleanFeature)) continue;
      if (checking != null) checking(entry.blockId ?? entry.path);
      final target = pocket ? cast(feature, PocketFeature).target : cast(feature, BooleanFeature).first;
      final before = target.currentShape() ?? throw new ParametricError("Missing supporting solid");
      final after = feature.currentShape() ?? throw new ParametricError("Missing solid operation result");
      final count = after.subshapeCount(CadKit.ShapeKind.Solid);
      if (count == 0) throw new ParametricError("The operation would remove the entire solid");
      if (!hole && !pocket && count > before.subshapeCount(CadKit.ShapeKind.Solid))
        throw new ParametricError("The pad must join the supporting solid");
      final change = after.volume() - before.volume();
      if (!Math.isFinite(change) || ((hole || pocket) ? change >= 0 : change <= 0))
        throw new ParametricError(hole ? "Hole misses the supporting solid" : "The profile must overlap the supporting solid");
    }
  }

  static function buildEdgeSelection(geometry:Null<String>,
      name:Null<String>,
      parallel:Null<Array<Float>>,
      position:Null<String>,
      axis:Null<Array<Float>>,
      expectedCount:Null<Int>,
      owner:String, ?edges:Array<cadkit.parametric.DocumentHxdSchema.HxdPartEdge>):Null<SelectionRecipe> {
    if (edges != null && edges.length > 0) {
      if (name != null || geometry != null || parallel != null || position != null || axis != null
          || (expectedCount != null && expectedCount != edges.length))
        throw new ParametricError('$owner has conflicting edge selectors or count');
      return new SelectionSet([for (edge in edges) {
        if (edge.header.id == null) throw new ParametricError("Assign a persistent ID to each edge");
        HxdEdgeSelector.recipe(edge.edge_name, edge.edge_geometry);
      }]).recipe();
    }
    if (name != null) {
      if (parallel != null || position != null || axis != null || (expectedCount != null && expectedCount != 1))
        throw new ParametricError('$owner cannot combine edge_name with an edge query');
      return HxdEdgeSelector.recipe(name, geometry ?? "any");
    }
    if (geometry == null && parallel == null && position == null && axis == null && expectedCount == null) return null;
    final par = parallel == null ? null : resolveVector(parallel, '$owner edge_parallel');
    final ax = axis == null ? null : resolveVector(axis, '$owner edge_axis');
    return new SelectionRecipe("edge",
      geometry ?? "any",
      par,
      position ?? "all",
      ax,
      expectedCount ?? 1);
  }

  static function resolvePlane(name:String, x:Float, y:Float, z:Float):Plane {
    final base = switch name {
      case "XY", "xy": Plane.XY();
      case "XZ", "xz": Plane.XZ();
      case "YZ", "yz": Plane.YZ();
      case other: throw new ParametricError('Unsupported plane "$other" (expected XY, XZ, or YZ)');
    };
    if (x == 0.0 && y == 0.0 && z == 0.0) return base;
    return new Plane(new Vector(x, y, z), base.xDirection, base.normal);
  }

  static function resolveVector(values:Array<Float>, owner:String):Vector {
    if (values.length != 3) throw new ParametricError('$owner requires 3 vector components');
    final vec = new Vector(values[0], values[1], values[2]);
    if (vec.length() < 1e-12) throw new ParametricError('$owner vector must not be zero');
    return vec.normalized();
  }

  /** Generated feature numbers must not leak into a saved pick, even in a nested profile name. */
  public static function requireStableName(name:String):Void {
    if (!name.contains("hxd-") || std.regex.Regex.compile("(^|[^a-z0-9_-])f[0-9]+:").unwrap().isMatch(name))
      throw new ParametricError("Assign persistent IDs to the features creating the selected geometry");
  }

  public static function holeXDirection(normal:Vector):Vector {
    final helper = Math.abs(normal.z) < 0.9 ? Vector.Z() : Vector.X();
    return helper.subtract(normal.scale(helper.dot(normal))).normalized();
  }

  static function indexFeature(map:Map<String, Feature>,
      header:BlockHeader,
      path:String,
      feature:Feature):Void {
    final label = labelOf(header);
    map.set(label, feature);
    map.set(HxdPath.slug(label), feature);
    map.set(path, feature);
    final id = header.id;
    if (id != null) map.set(id, feature);
  }

  static function resolveFeature(map:Map<String, Feature>, key:String, owner:String):Feature {
    final exact = map.get(key);
    if (exact != null) return exact;
    final bySlug = map.get(HxdPath.slug(key));
    if (bySlug != null) return bySlug;
    throw new ParametricError('Unknown feature reference "$key" in $owner');
  }

  static function readJsonValue(evaluator:Evaluator, key:String):JsonValue {
    return switch evaluator.resolve(key) {
      case Ok(Nil): JsonValue.Null;
      case Ok(Boolean(b)): JsonValue.Bool(b);
      case Ok(Text(s)): JsonValue.Text(s);
      case Ok(Number(amount, dim)) if (dim != ""):
        JsonValue.Object(JsonObject.of([
          new JsonField("amount", JsonValue.Number(amount)),
          new JsonField("dimension", JsonValue.Text(dim))
        ]));
      case Ok(Number(amount, _)):
        JsonValue.Number(amount);
      case Ok(_): throw new ParametricError('Unsupported param value for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function readQuantity(evaluator:Evaluator, key:String):Quantity {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, dim)) if (dim != ""): new Quantity(amount, dim);
      case Ok(_): throw new ParametricError('Expected dimensional quantity for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function readFloat(evaluator:Evaluator, key:String):Float {
    return switch evaluator.resolve(key) {
      case Ok(Number(amount, "")): amount;
      case Ok(_): throw new ParametricError('Expected scalar number for $key');
      case Err(message): throw new ParametricError(message);
    };
  }

  static function requireMillimetres(evaluator:Evaluator, key:String):Millimetres {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.LENGTH)
      throw new ParametricError('Expected length quantity for $key, got ${q.dimension}');
    return Millimetres.of(q.amount);
  }

  static function requireRadians(evaluator:Evaluator, key:String):Radians {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.ANGLE)
      throw new ParametricError('Expected angle quantity for $key, got ${q.dimension}');
    return Radians.of(q.amount);
  }

  static function requireLength(evaluator:Evaluator, key:String, mmPerUnit:Float):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.LENGTH)
      throw new ParametricError('Expected length quantity for $key, got ${q.dimension}');
    return q.amount / mmPerUnit;
  }

  static function requireAngle(evaluator:Evaluator, key:String):Float {
    final q = readQuantity(evaluator, key);
    if (q.dimension != Units.ANGLE)
      throw new ParametricError('Expected angle quantity for $key, got ${q.dimension}');
    return q.amount;
  }

  static function headerPath(header:BlockHeader):String {
    final label = header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
    return header.kind + "." + HxdPath.slug(label);
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}
