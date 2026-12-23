package cadkit.parametric;

import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxdCompiler.CompileOutput;
import cadkit.parametric.DocumentHxdCompiler.FeatureEntry;
import cadkit.parametric.DocumentHxdProjection.ProjectionResult;
import cadkit.parametric.DocumentHxdSchema.HxdPart;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.PocketFeature;
import materia.project.Patterns;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.json.Json;
import std.schema.Binding;
import std.schema.HxdDocument;
import std.schema.HxdPath;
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
  @:borrowed public function result():Shape return document.result();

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
      steps.push({
        id: id,
        label: entry.label == "" ? kind + " #" + id : entry.label,
        kind: kind,
        nativeIndex: index,
        active: entry.outputFeature.active
      });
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
    return {names: names, owners: owners, byStep: byStep};
  }

  // Include generated tools when testing the inputs of an authored operation.
  static function uses(entry:FeatureEntry, input:Feature):Bool {
    return entry.outputFeature.dependencyFeatures().indexOf(input) >= 0
      || (entry.editableFeature != entry.outputFeature
      && entry.editableFeature.dependencyFeatures().indexOf(input) >= 0);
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
        if (!other.outputFeature.active
          && uses(entry, other.outputFeature)) return Err("Restore " + other.label + " first");
    }
    return Ok((try hxd.setField(id, "active", feature.active ? "false" : "true")).source);
  }

  /**
   * Stage the removal of an unused feature. Suppressed consumers count too, because their source still names it.
   * An output that named the feature moves to the solid it modified.
   */
  public function deleteSource(id:String):Result<String, String> {
    final entry = entriesByBlockId.get(id);
    final block = blockById(id);
    if (entry == null || block == null) return Err("Assign a persistent feature ID first");
    final fields = relatedFields(block, true);
    final consumers:Array<String> = [];
    for (step in timeline()) {
      final other = entriesByBlockId.get(step.id) ?? entriesByPath.get(step.id);
      if (other == null || other.path == entry.path) continue;
      final node = hxd.findBlock(step.id);
      if (uses(other, entry.outputFeature) || (node != null && containsRelated(node, fields)))
        consumers.push(step.label);
    }
    if (consumers.length > 0) return Err("Delete " + consumers.join(", ") + " first • "
      + (consumers.length == 1 ? "it depends on " : "they depend on ") + entry.label);
    var staged = try hxd.restructure([StructureEdit.Delete(block)]);
    final root = binding.document.roots[0];
    final body = root.children.find(child -> child.kind == "body" && child.children.contains(block));
    if (body != null) staged = try releaseOutput(staged, body, entry);
    staged = try releaseOutput(staged, root, entry);
    return Ok(staged.source);
  }

  /** Keep the output of `owner` (the part or a body) on the solid that `removed` modified. */
  function releaseOutput(staged:HxdDocument<HxdPart>, owner:Block,
      removed:FeatureEntry):Result<HxdDocument<HxdPart>, String> {
    final body = owner.kind == "body" ? part.body.find(item -> removed.bodyName
      == DocumentHxdCompiler.labelOf(item.header)) : null;
    final solids:Array<FeatureEntry> = [];
    // An implicit output is the last solid: in source order for a body, in evaluation order for the part.
    final paths = body != null ? owner.children.map(HxdPath.blockPath) : timeline().map(step -> step.id);
    for (key in paths) {
      final entry = entriesByPath.get(key) ?? entriesByBlockId.get(key);
      if (entry != null && entry.solid) solids.push(entry);
    }
    final source = DocumentHxdCompiler.baseSolid(removed.outputFeature);
    final base = source == null ? null : solids.find(entry -> entry.outputFeature == source);
    final key = owner.id ?? hxd.blockPath(owner);
    final declared = body != null ? body.output : part.output;
    if (declared == null) {
      final last = solids.length - 1;
      if (base == null || last < 1 || solids[last].path != removed.path || solids[last - 1].path == base.path)
        return Ok(staged);
    } else {
      if (declared != removed.blockId && declared != removed.path
        && HxdPath.slug(declared) != HxdPath.slug(removed.label)) return Ok(staged);
      if (owner.field("output")?.expression.match(Text(_)) != true)
        return Err("Edit the output expression in HXD before deleting " + removed.label);
      if (base == null) return staged.removeField(key, "output");
    }
    return staged.setField(key, "output", Json.print(Text(base.blockId ?? base.label)));
  }

  /** The features a text reference may mean, by the compiler's precedence: ID, then exact name, then name as a path. */
  function featuresNamed(text:String):Array<FeatureEntry> {
    final byId = entriesByBlockId.get(text);
    if (byId != null) return [byId];
    final exact = [for (entry in entriesByPath) if (entry.label == text || entry.path == text) entry];
    if (exact.length > 0) return exact;
    return [for (entry in entriesByPath) if (HxdPath.slug(entry.label) == HxdPath.slug(text)) entry];
  }

  /**
   * Stage a new name for a feature. Formulas that read it follow the name. Fields that gave the old name as text take
   * the feature's ID instead, which no later rename changes.
   */
  public function renameSource(id:String, label:String):Result<String, String> {
    final entry = entriesByBlockId.get(id);
    final block = blockById(id);
    if (entry == null || block == null) return Err("Assign a persistent feature ID first");
    final name = label.trim();
    if (name == "") return Err("Enter a name for the feature");
    if (block.labels.length == 0) return Err("Name this feature in HXD first");
    if (name == entry.label) return Ok(source);
    final slug = HxdPath.slug(name);
    for (other in entriesByPath) {
      if (other.path == entry.path) continue;
      if (other.label.toLowerCase() == name.toLowerCase()) return Err("Another feature is named " + other.label);
      if (other.blockId == name || other.blockId == slug) return Err(name + " is the ID of " + other.label);
      // A name without Latin letters or digits has the path "_", which says nothing about how alike two names are.
      if (other.path == block.kind + "." + slug || (slug != "_" && HxdPath.slug(other.label) == slug))
        return Err(name + " is too similar to " + other.label);
    }
    final edits:Array<{field:Field, value:Value}> = [];
    final lists:Array<{owner:String, field:String, text:String}> = [];
    final target:FeatureEntry = entry;
    var unclear = false;
    function refers(text:String):Bool {
      final named = featuresNamed(text);
      if (text == id || !named.contains(target)) return false;
      if (named.length > 1) unclear = true;
      return true;
    }
    function follow(owner:Block, names:Array<String>):Void {
      for (key in names) {
        final field = owner.field(key);
        if (field == null) continue;
        switch field.expression {
          case Text(text): if (refers(text)) edits.push({field: field, value: Value.Text(id)});
          case Items(items):
            var changed = false;
            final next:Array<String> = [];
            for (item in items) switch item {
              case Text(text):
                final renamed = refers(text);
                if (renamed) changed = true;
                next.push(Json.print(Text(renamed ? id : text)));
              default:
            }
            if (changed && next.length != items.length) unclear = true;
            if (changed) lists.push({
              owner: owner.id ?? hxd.blockPath(owner),
              field: key,
              text: "[" + next.join(", ") + "]"
            });
          default:
        }
      }
    }
    function visit(feature:Block):Void {
      follow(feature, switch feature.kind {
        case "boolean": ["first", "second"];
        case "constrained": ["support"];
        case "hole": ["target"];
        case "loft": ["sections"];
        case "sweep": ["profile", "path"];
        default: ["source"];
      });
      for (child in feature.children) if (child.kind == "projectEdge") follow(child, ["source"]);
    }
    final root = hxd.document.roots[0];
    follow(root, ["output"]);
    for (child in root.children) {
      if (child.kind == "body") {
        follow(child, ["output"]);
        for (feature in child.children) visit(feature);
      } else visit(child);
    }
    if (unclear) return Err("Refer to " + entry.label + " by its ID in HXD before renaming it");
    var staged = hxd;
    if (edits.length > 0) staged = try staged.edit(edits);
    for (list in lists) staged = try staged.setField(list.owner, list.field, list.text);
    return Ok((try staged.renameBlock(id, name)).source);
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
    final body = part.body.find(item -> moving.bodyName == DocumentHxdCompiler.labelOf(item.header));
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
            if (uses(after, before.outputFeature) || containsRelated(node, fields)) reason = after.label
              + " depends on " + before.label;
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
      case Ok(next): Ok({source: next.source, order: order});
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
  /** Parse a `.part.hxd` source string and compile it to a live `cadkit.parametric.Document`. */
  public static function parse(source:String, ?schema:Schema, ?context:Context,
      ?onFailure:String->Void):Result<DocumentHxd, String> {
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

  static function buildFresh(hxd:HxdDocument<HxdPart>, ?onFailure:String->Void,
      ?producer:String):Result<DocumentHxd, String> {
    final compiled = try DocumentHxdCompiler.compile(hxd.binding, onFailure, producer);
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
  @:borrowed public function featureByBlockId(id:String):Null<Feature> {
    final entry = entriesByBlockId.get(id);
    return entry == null ? null : entry.outputFeature;
  }

  /** The editable drilling tool, including cuts whose displayed feature is a boolean. */
  @:borrowed public function holeByBlockId(id:String):Null<HoleFeature> {
    final entry = entriesByBlockId.get(id);
    return entry != null && entry.editableFeature is HoleFeature ? cast(entry.editableFeature, HoleFeature) : null;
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
      final result = DocumentHxdProjection.projectIncremental(binding.value, entriesByPath, hasProjections, evaluator);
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

  public function dispose():Void close();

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
      DocumentHxdCompiler.checkSolidOperations(entriesByPath);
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

  /** Generated feature numbers must not leak into a saved pick, even in a nested profile name. */
  public static function requireStableName(name:String):Void {
    if (!name.contains("hxd-") || Patterns.compile("(^|[^a-z0-9_-])f[0-9]+:").isMatch(name))
      throw new ParametricError("Assign persistent IDs to the features creating the selected geometry");
  }

  public static function holeXDirection(normal:Vector):Vector {
    final helper = Math.abs(normal.z) < 0.9 ? Vector.Z() : Vector.X();
    return helper.subtract(normal.scale(helper.dot(normal))).normalized();
  }
}
