package materia.cad.parametric;

import materia.component.Blueprint;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonCompileContext.FeatureNode;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartBody;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.DraftFeature;
import materia.cad.parametric.features.SplitFeature;
import materia.cad.parametric.features.ThreadFeature;
import materia.cad.parametric.features.SolidEditFeature;
import materia.cad.parametric.features.ToolCollectionFeature;
import materia.cad.ir.HxonLowererValues;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.ir.PartBodyTable;
import materia.cad.ir.PartBodyTable.PartBodyMetadata;
import materia.cad.ir.PartBodyTable.PartBodyScope;
import materia.spatial.LengthUnit;
import std.document.Block;
import std.schema.Binding;
import std.schema.BlockHeader;

typedef FeatureEntry = {
  final kind:String;
  final path:String;
  final blockId:Null<String>;
  final label:String;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final bodyName:Null<String>;
  final solid:Bool;
  /** The negative half of a split that keeps both; `outputFeature` is the positive one. */
  final ?negativeHalf:Feature;
}

/** One finished body of a part and the feature that produced its solid. */
typedef BodyOutput = {
  final name:String;
  final output:Feature;
  final metadata:PartBodyMetadata;
}

typedef DatumAxisData = {
  final origin:Vector;
  final direction:Vector;
}

typedef CompileOutput = {
  final document:Document;
  final mmPerUnit:Float;
  final entriesByPath:Map<String, FeatureEntry>;
  final entriesByBlockId:Map<String, FeatureEntry>;
  final elementsByBodyId:Map<String, Element>;
  final bodies:Array<BodyOutput>;
  final datumPlanes:Map<String, Plane>;
  final datumAxes:Map<String, DatumAxisData>;
  final hasProjections:Bool;
}

class DocumentHxonCompiler {
  /** The solid an operation modifies, or null for one that starts a new solid. */
  internal static function baseSolid(feature:Feature, ?extensions:Array<PartHxonExtension>):Null<Feature> {
    if (feature is BooleanFeature) return feature.first;
    if (feature is PocketFeature) return feature.target;
    if (feature is FilletFeature) return feature.source;
    if (feature is SolidEditFeature) return feature.source;
    if (feature is LinearPatternFeature) return feature.source;
    if (feature is PolarPatternFeature) return feature.source;
    if (feature is ShellFeature) return feature.source;
    if (feature is DraftFeature) return feature.source;
    if (feature is MirrorFeature) return feature.source;
    if (feature is SplitFeature) return feature.target;
    if (feature is ChamferFeature) return feature.source;
    if (feature is ThreadFeature && feature.target != null) return feature.target;
    if (extensions != null) {
      for (ext in extensions) {
        final base = ext.baseSolid(feature);
        if (base != null) return base;
      }
    }
    return null;
  }

  static function visibleOutput(feature:Feature, ?extensions:Array<PartHxonExtension>):Feature {
    var current = feature;
    while (!current.active) {
      current = baseSolid(current, extensions)
        ?? throw ParametricError("Cannot suppress the output without a base solid");
    }
    return current;
  }

  internal static function compile(binding:Binding<HxonPart>, ?onFailure:(String) -> Void,
      ?producer:String, ?extensions:Array<PartHxonExtension>,
      ?assetStore:AssetStore):Result<CompileOutput, String> {
    final part = binding.value;
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(part.length_unit);
    } catch (error:Exception) {
      return Err('part "${labelOf(part.header)}" invalid length_unit "${part.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;
    final extensionByKind = Map<String, PartHxonExtension>();
    if (extensions != null) {
      for (ext in extensions) {
        for (kind in ext.blockKinds()) {
          final existing = extensionByKind.get(kind);
          if (existing != null && existing != ext) {
            return Err('Duplicate PartHxonExtension handler for block kind "$kind": "${existing.id()}" and "${ext.id()}"');
          }
          extensionByKind.set(kind, ext);
        }
      }
    }
    final bodies = Map<String, HxonPartBody>();

    final cadDoc = Document(null, true, part.length_unit);
    cadDoc.assetStore = assetStore;
    // The solids come from one checkpointed run; features it cannot do are evaluated here on top of them.
    final checkpoints = producer == null ? FeatureGraphCheckpoints.lower(binding, {
      documentNames: true,
      document: {extensions: extensions, assetStore: assetStore}
    }) : null;
    defer checkpoints?.close();
    if (checkpoints != null) cadDoc.checkpoints = checkpoints.documentShapes();
    defer cadDoc.checkpoints = Map();
    final context = DocumentHxonCompileContext(binding, mmPerUnit, cadDoc, assetStore);
    final sketchBuilder = DocumentHxonSketchBuilder(context);
    final featureEval = DocumentHxonFeatureEval(context);
    final finishEval = DocumentHxonFinishEval(context);
    final entriesByPath = context.entriesByPath;
    final entriesByBlockId = context.entriesByBlockId;
    final featureLookup = context.featureLookup;
    final bodyTable = context.bodyTable;
    final elementsByBodyId = Map<String, Element>();
    final bodyBlocks = [for (child in binding.document.roots[0].children) if (child.kind == "body") child];
    for (index in 0...part.body.length) bodies.set(context.keyOf(bodyBlocks[index]), part.body[index]);
    var lastSolidFeature:Null<Feature> = null;
    final bodyOutputs:Array<BodyOutput> = [];

    // Collect every authored feature block with its enclosing body label so we can resolve
    // feature dependencies topologically (e.g. after StructureTransaction.Move appends a block).
    final nodesInOrder:Array<FeatureNode> = [];
    final bodyNodes:Array<{block:Block, body:HxonPartBody, featurePaths:Array<String>}> = [];

    function registerNode(node:Block, bodyName:Null<String>):Void {
      final path = context.keyOf(node);
      final rec:FeatureNode = {node: node, path: path, bodyName: bodyName};
      nodesInOrder.push(rec);
      final id = node.id;
      if (id != null) context.nodeLookup.set(id, rec);
    }

    final rootBlock = binding.document.roots[0];
    final declaredBodies = PartBodyTable.declared(rootBlock, context.keyOf, binding.model);
    for (name => properties in declaredBodies) {
      _ = try Blueprint.parseBodyName(name);
      bodyTable.describe(name, properties);
    }
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") {
        continue;
      }
      if (child.kind == "body") {
        final bodyPath = context.keyOf(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null) return Err('Missing bound body at $bodyPath');
        final bodyLabel = PartBodyTable.labelOf(child);
        final featurePaths:Array<String> = [];
        for (featNode in child.children) {
          registerNode(featNode, bodyLabel);
          featurePaths.push(context.keyOf(featNode));
        }
        bodyNodes.push({block: child, body: bodyData, featurePaths: featurePaths});
        continue;
      }
      registerNode(child, null);
    }

    final visiting = Map<String, Bool>();
    final compiledSolids = Map<String, Bool>();
    var building:Null<String> = null;

    try {
      context.compileRecord = function(rec:FeatureNode):Void {
        if (entriesByPath.exists(rec.path) || context.datumPathsDone.exists(rec.path)) return;
        if (visiting.exists(rec.path)) throw ParametricError('Cyclic feature dependency involving ${rec.path}');
        visiting.set(rec.path, true);
        final previous = building;
        building = rec.node.id ?? rec.path;
        final node = rec.node;
        final path = rec.path;
        final bodyName = rec.bodyName;
        final nodeKey = context.keyOf(node);
        if (node.kind == "datumPlane" || node.kind == "datumAxis") {
          sketchBuilder.buildDatum(node, path);
          building = previous;
          visiting.remove(rec.path);
          return;
        }
        final outer = {
          scope: context.scope,
          takenKey: context.takenKey,
          spentKeys: context.spentKeys,
          splitHalf: context.splitHalf
        };
        final namedBody = node.field("body") == null ? null
          : context.valid(Blueprint.parseBodyName(HxonLowererValues.resolveText(binding.model, nodeKey + ".body", "")),
          '$path: ');
        context.scope = PartBodyScope(namedBody, bodyName);
        context.takenKey = null;
        context.spentKeys = [];
        context.splitHalf = null;
        final built:Null<PartHxonBuildResult> = switch node.kind {
          case "sketch", "constrained", "profile":
            sketchBuilder.build(node, path);
          case "block", "cylinder", "import", "extrude", "revolve", "linearPattern", "circularPattern", "sweep", "loft",
            "helix", "rib", "thread", "mirror", "split", "boolean", "combine":
            featureEval.build(node, path, bodyName);
          case "hole", "fillet", "delete_face", "offset_face", "chamfer", "shell", "draft":
            finishEval.build(node, path, bodyName);
          default:
            final ext = extensionByKind.get(node.kind);
            if (ext != null) {
              final compiled = ext.compileBlock(node.kind, path, node, part, cadDoc, mmPerUnit, context.compileByRef);
              final base = compiled == null ? null : baseSolid(compiled.outputFeature, extensions);
              if (base != null) _ = context.spendSolid(base);
              compiled;
            } else if (node.kind.startsWith("sheet")) {
              throw ParametricError('Extension block "${node.kind}" requires a registered PartHxonExtension (use SheetHxon.parse or pass SheetHxon.extensions())');
            } else {
              null;
            }
        };

        building = previous;
        visiting.remove(rec.path);
        final ownScope = context.scope;
        final inputKey = context.takenKey;
        final spent = context.spentKeys;
        final half = context.splitHalf;
        context.scope = outer.scope;
        context.takenKey = outer.takenKey;
        context.spentKeys = outer.spentKeys;
        context.splitHalf = outer.splitHalf;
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
          cadDoc.nameFeature(outputFeature, "hxon-" + stableId);
          if (editableFeature != outputFeature) cadDoc.nameFeature(editableFeature, "hxon-" + stableId + "-tool");
          if (half != null) cadDoc.nameFeature(half.feature, "hxon-" + stableId + "__negative");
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
          bodyName: bodyName,
          negativeHalf: half?.feature
        };
        entriesByPath.set(path, entry);
        final id = header.id;
        if (id != null) {
          entriesByBlockId.set(id, entry);
          featureLookup.set(id, outputFeature);
        }
        if (isSolid) {
          compiledSolids.set(path, true);
          lastSolidFeature = outputFeature;
          context.addSolid(path, outputFeature);
          for (key in spent) bodyTable.spend(key);
          if (half != null) {
            final negativeKey = path + "__negative";
            context.addSolid(negativeKey, half.feature);
            bodyTable.commitSplit(path, negativeKey, half.names);
          } else {
            bodyTable.commit(path, ownScope, inputKey);
            final name = bodyTable.ownerOf(path);
            // Sheet metal names its stock in `material`.
            final hasMaterial = node.field("material") != null && node.kind != "sheetBase";
            if (name != null && inputKey == null && !declaredBodies.exists(name)
              && (hasMaterial || node.field("export") != null)) {
              final read = PartBodyTable.readMetadata(node, nodeKey, binding.model);
              bodyTable.describe(name, PartBodyMetadata(hasMaterial ? read.material : null, read.export));
            }
          }
        }
      };

      if (producer == null) {
        for (rec in nodesInOrder) context.compileRecord(rec);
      }
      else {
        cadDoc.setOutput(visibleOutput(context.compileByRef(producer, "reference repair"), extensions));
      }

      if (producer == null) {
        final inconsistent = bodyTable.problem();
        if (inconsistent != null) throw ParametricError(inconsistent);
        for (head in bodyTable.finish()) {
          final solid = context.solidByKey.get(head.featureId);
          if (solid != null) {
            bodyOutputs.push({
              name: head.name,
              output: visibleOutput(solid, extensions),
              metadata: head.metadata
            });
          }
        }
        final shown = Map<String, Bool>();
        for (bodyInfo in bodyNodes) {
          final bodyData = bodyInfo.body;
          if (!bodyData.active) continue;
          final bodyLabel = PartBodyTable.labelOf(bodyInfo.block);
          var lastBodySolid:Null<Feature> = null;
          for (featPath in bodyInfo.featurePaths) {
            if (compiledSolids.exists(featPath)) {
              final entry = entriesByPath.get(featPath);
              if (entry != null) lastBodySolid = entry.outputFeature;
            }
          }
          final bodyOutName = bodyData.output;
          final bodyOut = bodyOutName != null
            ? context.resolveFeature(bodyOutName, 'body "$bodyLabel" output')
            : (bodyOutputs.find(item -> item.name == bodyLabel)?.output ?? lastBodySolid);
          if (bodyOut != null) {
            shown.set(bodyLabel, true);
            final element = cadDoc.createElement(bodyLabel, visibleOutput(bodyOut, extensions));
            final bodyId = bodyData.header.id;
            if (bodyId != null) elementsByBodyId.set(bodyId, element);
          }
        }
        if (bodyOutputs.length > 1) {
          for (body in bodyOutputs) {
            if (!shown.exists(body.name)) _ = cadDoc.createElement(body.name, body.output);
          }
        }
      }

      final explicitOutput = part.output;
      if (producer == null && explicitOutput != null) {
        cadDoc.setOutput(visibleOutput(context.resolveFeature(explicitOutput,
          'part "${labelOf(part.header)}" output'), extensions));
      } else if (producer == null && lastSolidFeature != null) {
        final exported = [for (body in bodyOutputs) if (body.metadata.export) body];
        if (exported.length == 0) throw ParametricError("The part exports none of its bodies");
        cadDoc.setOutput(if (exported.length > 1) {
          cadDoc.add(ToolCollectionFeature([for (body in exported) body.output], [for (body in exported) body.name]));
        } else if (bodyOutputs.length > 1) {
          exported[0].output;
        } else {
          visibleOutput(lastSolidFeature, extensions);
        });
      }

      cadDoc.recompute();
      checkSolidOperations(entriesByPath, id -> building = id);
      building = null;
      for (sketch in context.projectedSketches) {
        for (edge in sketch.externals()) {
          if (edge.state == "dangling") {
            for (entry in entriesByPath) {
              if (entry.outputFeature == sketch) building = entry.blockId ?? entry.path;
            }
            throw ParametricError('projectEdge #${edge.id}: ${edge.message}');
          }
        }
      }
      return Ok({
        document: cadDoc,
        hasProjections: context.projectedSketches.length > 0,
        mmPerUnit: mmPerUnit,
        entriesByPath: entriesByPath,
        entriesByBlockId: entriesByBlockId,
        elementsByBodyId: elementsByBodyId,
        bodies: bodyOutputs,
        datumPlanes: context.datumPlanes,
        datumAxes: context.datumAxes
      });
    } catch (error:Exception) {
      if (error is RecomputeError) {
        final failed = error.feature.toInt();
        for (entry in entriesByPath) {
          if (entry.outputFeature.id.toInt() == failed || entry.editableFeature.id.toInt() == failed)
            building = entry.blockId ?? entry.path;
        }
      }
      if (!cadDoc.isClosed()) cadDoc.close();
      final owner = building;
      if (onFailure != null && owner != null) onFailure(owner);
      return Err(error.message);
    }
  }

  /** A successful kernel operation can still miss the body or create a detached solid. */
  internal static function checkSolidOperations(entries:Map<String, FeatureEntry>, ?checking:(String) -> Void):Void {
    for (entry in entries) {
      final feature = entry.outputFeature;
      if (feature.active && (entry.kind == "loft" || entry.kind == "sweep")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw ParametricError("Missing profile operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) != 1 || !(result.volume() > 0))
          throw ParametricError("Profiles must produce one solid");
      }
      if (feature.active && (entry.kind == "helix" || entry.kind == "rib" || entry.kind == "thread"
        || entry.kind == "split")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw ParametricError("Missing operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) < 1 || !(result.volume() > 0))
          throw ParametricError('${entry.kind} must produce a positive-volume solid');
      }
      final hole = entry.kind == "hole";
      if ((!hole && entry.kind != "extrude") || !feature.active) continue;
      final pocket = feature is PocketFeature;
      final cutLike = hole || pocket || (feature is BooleanFeature && feature.operation == BooleanOperation.Cut);
      final commonLike = feature is BooleanFeature && feature.operation == BooleanOperation.Common;
      final target = switch feature {
        case cut is PocketFeature: cut.target;
        case operation is BooleanFeature: operation.first;
        case _: continue;
      };
      if (checking != null) checking(entry.blockId ?? entry.path);
      final before = target.currentShape() ?? throw ParametricError("Missing supporting solid");
      final after = feature.currentShape() ?? throw ParametricError("Missing solid operation result");
      final count = after.subshapeCount(CadKit.ShapeKind.Solid);
      if (count == 0) throw ParametricError("The operation would remove the entire solid");
      if (!cutLike && !commonLike && count > before.subshapeCount(CadKit.ShapeKind.Solid))
        throw ParametricError("The pad must join the supporting solid");
      if (commonLike) {
        if (!(after.volume() > 0)) throw ParametricError("Common extrusion produced an empty solid");
        continue;
      }
      final change = after.volume() - before.volume();
      final least = FeatureGraphCheckpoints.LEAST_CHANGE * before.volume();
      if (!Math.isFinite(change) || (cutLike ? -change : change) <= least) {
        throw ParametricError(hole
          ? "Hole misses the supporting solid" : "The profile must overlap the supporting solid");
      }
    }
  }

  internal static function labelOf(header:BlockHeader):String return HxonPartGraph.labelOf(header);
}
