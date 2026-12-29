package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.modeling.Part;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.cad.parametric.BlueprintCompiler.ResolvedPort;
import materia.cad.parametric.FeatureGraph.MarshaledFeatureGraph;
import materia.cad.parametric.FeatureGraph.MultiBodyShapes;
import materia.cad.parametric.FeatureGraphCheckpoints.CheckpointOptions;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.PartBodySource;
import materia.project.authoring.PurePartComponent;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;
import std.expression.Units;
import std.expression.Value;

/** The solids a part imports, by key. This owns the shapes. */
internal class PreloadedImportShapes {
  internal function new(internal final boundsByKey:Map<String, FeatureGraphImportedMesh>,
      internal final shapesByKey:Map<String, Shape>, final ownedShapes:Array<Shape>) {}

  internal function close():Void {
    for (shape in ownedShapes) shape.close();
  }
}

private typedef BatchCompileRequest = {
  componentId:String,
  features:ReadonlyArray<BlueprintFeature>,
  ports:ReadonlyArray<BlueprintPort>,
  tagPrefix:String,
  explicitOutputId:Null<String>,
  ?importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>,
  ?importedShapesByKey:Map<String, Shape>
}

/** A feature list whose external kinds have become imports of the solids in `imports`. */
private typedef ExternalFeatureShapes = {
  features:Array<BlueprintFeature>,
  meshes:Array<FeatureGraphImportedMesh>,
  imports:PreloadedImportShapes
}

/** The solid of one part, and what its ports are resolved with. */
internal typedef CompiledPartOutput = {
  part:Part,
  document:Null<Document>,
  mmPerUnit:Float,
  featuresById:Map<String, Feature>,
  exportedFeatureShapes:Map<String, Shape>,
  finalFeatureIds:Map<String, Bool>
}

/**
 * Compiles part bodies into B-rep solids: feature lists, `.part.hxon` documents and their named bodies, and the
 * assets they import.
 */
internal class BlueprintPartBodyCompiler {
  internal static function preloadImportedShapes(source:String,
      assetStore:Null<AssetStore>):Result<Null<PreloadedImportShapes>, String> {
    final hxon = switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(doc): doc;
      case Err(_): return Ok(null);
    };
    final part = hxon.value;
    if (part.length_unit != "mm") return Ok(null);
    final activeImports:Array<DocumentHxonSchema.HxonPartImport> = [];
    for (imp in part.imports) {
      if (imp.active) activeImports.push(imp);
    }
    for (body in part.body) {
      if (!body.active) continue;
      for (imp in body.imports) {
        if (imp.active) activeImports.push(imp);
      }
    }
    if (activeImports.length == 0) return Ok(null);

    final tempStore = assetStore == null ? AssetStore.empty(true) : null;
    defer {
      tempStore?.close();
    }
    final store = assetStore ?? tempStore ?? AssetStore.empty(true);
    final boundsByKey = Map<String, FeatureGraphImportedMesh>();
    final shapesByKey = Map<String, Shape>();
    final ownedShapes:Array<Shape> = [];
    var committed = false;
    defer {
      if (!committed) {
        for (s in ownedShapes) s.close();
      }
    }
    for (imp in activeImports) {
      final sha = imp.sha256.trim().toLowerCase();
      final key = imp.solid >= 0 ? '$sha#${imp.solid}' : sha;
      if (shapesByKey.exists(key)) continue;
      final whole = try store.loadShape(imp.asset, sha, imp.format);
      final target:Shape = if (imp.solid >= 0) {
        defer whole.close();
        final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
        if (imp.solid >= count) {
          return Err('Asset "${imp.asset}" ($sha) has $count solid(s); requested solid index ${imp.solid} is out of range');
        }
        whole.subshape(CadKit.ShapeKind.Solid, imp.solid);
      } else {
        whole;
      };
      ownedShapes.push(target);
      final stubMesh = boundsMesh(key, target);
      boundsByKey.set(key, stubMesh);
      shapesByKey.set(key, target);
      if (imp.solid < 0) {
        boundsByKey.set(sha, stubMesh);
        shapesByKey.set(sha, target);
      }
    }
    committed = true;
    return Ok(PreloadedImportShapes(boundsByKey, shapesByKey, ownedShapes));
  }

  /** Compile every exported body of the part `whole` in one run and resolve the ports on each. */
  internal static function compileMaster(whole:Blueprint,
      assetStore:Null<AssetStore>):Result<CompiledBlueprint, String> {
    final hxon = whole.hxonSource();
    if (hxon == null) return Err("only a .part.hxon part has named bodies");
    final source = try PartComponent.applyParams(hxon.source, hxon.params)
      .mapErr(reason -> 'failed applying params: $reason');
    final described = try PurePartComponent.describe(hxon.documentId, source, whole.version);
    final part = try described.build(Map());

    final bodies = Map<String, CompiledBlueprint>();
    var document:Null<DocumentHxon> = null;
    var executed:Null<MultiBodyShapes> = null;
    var preloaded:Null<PreloadedImportShapes> = null;
    var checkpoints:Null<FeatureGraphCheckpoints> = null;
    var committed = false;
    // Solids with their threads, made for this compile.
    final marked:Array<Shape> = [];
    defer {
      for (shape in marked) shape.close();
      document?.close();
      executed?.close();
      checkpoints?.close();
      preloaded?.close();
      if (!committed) {
        for (body in bodies) body.close();
      }
    }
    if (whole.assets.length > 0 || source.contains("import"))
      preloaded = try preloadImportedShapes(source, assetStore);

    // Every body's solid, and the shape and unit its ports are resolved with.
    final solids = Map<String, Shape>();
    final featureShapes = Map<String, Shape>();
    var mmPerUnit = 1.0;
    final options:CheckpointOptions = {
      allBodies: true,
      importedMeshes: preloaded?.boundsByKey,
      importedShapes: preloaded?.shapesByKey
    };
    final exact = try lowerNamed(source, options);
    checkpoints = exact;
    final graph = exact?.graph;
    final lowered = graph != null || needsDocument(source) ? null : try FeatureGraphLowerer.tryLowerSource(source, null,
      null, options.importedMeshes, true);
    // A thread only the document can place sends the whole part to it.
    var unmarked = false;
    if (exact != null && graph != null) {
      for (body in graph.bodies) {
        if (!body.metadata.export) continue;
        final selected = try graph.forBody(body.name);
        switch exact.threaded(try exact.shape(body.featureId), selected.features) {
          case Ok(shape):
            marked.push(shape);
            solids.set(body.name, shape);
          case Err(reason):
            if (!needsDocument(source)) return Err('body "${body.name}": $reason');
            unmarked = true;
        }
      }
      for (port in part.ports) {
        if (port.anchor is TopologyAnchor(target)) {
          if (exact.shape(target.feature) is Ok(shape)) featureShapes.set(target.feature, shape);
        }
      }
    } else if (lowered != null) {
      final program = try FeatureGraphProgram.fromFeatures(lowered.features, 0, lowered.tagPrefix,
        lowered.outputFeatureId, hxon.documentId, lowered.importedMeshes, lowered.bodies);
      final portFeatures:Array<String> = [];
      for (port in part.ports) {
        if (port.anchor is TopologyAnchor(target)) portFeatures.push(target.feature);
      }
      final shapes = try FeatureGraph.executeMultiBody(program, hxon.documentId, portFeatures,
        preloaded?.shapesByKey);
      executed = shapes;
      for (name in program.exportedBodies()) {
        final solid = shapes.body(name);
        if (solid != null) solids.set(name, solid);
      }
      for (id in portFeatures) {
        final shape = shapes.feature(id);
        if (shape != null) featureShapes.set(id, shape);
      }
    }
    if (unmarked || (graph == null && lowered == null)) {
      solids.clear();
      featureShapes.clear();
      final doc = try DocumentHxon.parse(source, null, null, null, null, assetStore);
      document = doc;
      mmPerUnit = LengthUnit.metresPerUnit(doc.part.length_unit) * 1000.0;
      for (body in doc.bodies) {
        if (!body.metadata.export) continue;
        final solid = body.output.currentShape();
        if (solid == null) return Err('body "${body.name}" produced no shape');
        solids.set(body.name, solid);
      }
      for (step in doc.timeline()) {
        final shape = doc.featureByBlockId(step.id)?.currentShape();
        if (shape != null) featureShapes.set(step.id, shape);
      }
    }

    for (name => solid in solids) {
      final blueprint = try PurePartComponent.bodyBlueprint(part, name);
      final ports = Map<String, ResolvedPort>();
      for (port in blueprint.ports) {
        switch BlueprintAnchorResolver.resolvePort(port, solid, Map(), featureShapes, Map(), Map(), mmPerUnit) {
          case Ok(found): ports.set(port.name, found);
          case Err(reason):
            // A port that names neither its body nor a feature may be on just one of the bodies.
            final placed = port.metadata.exists("body") || switch port.anchor {
              case TopologyAnchor(target): target.feature != "";
              case DatumFrame(_): true;
            };
            if (placed) return Err('body "$name" port "${port.name}": $reason');
        }
      }
      bodies.set(name, CompiledBlueprint({
        componentId: blueprint.componentId,
        version: blueprint.version,
        blueprintHash: blueprint.hash(),
        part: Part(solid.cloneShape()),
        document: null,
        ports: ports,
        facets: blueprint.facets
      }));
    }
    final compound = Shape.compound([for (body in bodies) body.part.shape]);
    committed = true;
    return Ok(CompiledBlueprint({
      componentId: hxon.documentId,
      version: whole.version,
      blueprintHash: whole.hash(),
      part: Part(compound),
      document: null,
      ports: Map(),
      facets: part.facets,
      children: bodies
    }));
  }

  /**
   * Compile one part, from its feature list or its document. A document runs on the FeatureGraph with the names
   * `DocumentHxon` gives; one that does not lower at all, such as a sweep of a curved sketch, is evaluated by
   * `DocumentHxon`.
   */
  internal static function compilePart(blueprint:Blueprint, partSource:PartBodySource,
      pass:BlueprintCompilePass):Result<CompiledPartOutput, String> {
    final assetStore = pass.assetStore;
    var lowered:Null<LoweredFeatureGraph> = null;
    var preloadedImports:Null<PreloadedImportShapes> = null;
    var fallbackSource:Null<String> = null;

    defer preloadedImports?.close();

    switch partSource {
      case Features(features):
        final provider = pass.externalFeature;
        if (provider == null || features.all(feature -> FeatureGraphProgram.encodes(feature.kind))) {
          lowered = LoweredFeatureGraph(features, null, "bp-");
        } else {
          final external = try buildExternalFeatures(blueprint.componentId, features, provider);
          preloadedImports = external.imports;
          lowered = LoweredFeatureGraph(external.features, null, "bp-", external.meshes);
        }

      case HxonSource(_documentId, source, params):
        final effectiveSource = switch PartComponent.applyParams(source, params) {
          case Ok(s): s;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
        };
        fallbackSource = effectiveSource;
        if (blueprint.assets.length > 0 || effectiveSource.contains("import")) {
          preloadedImports = switch preloadImportedShapes(effectiveSource, assetStore) {
            case Ok(p): p;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
          };
        }
        final options:CheckpointOptions = {
          importedMeshes: preloadedImports?.boundsByKey,
          importedShapes: preloadedImports?.shapesByKey
        };
        final exact = switch lowerNamed(effectiveSource, options) {
          case Ok(found): found;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
        };
        if (exact != null) {
          defer exact.close();
          final graph = exact.graph;
          if (graph != null) {
            switch checkpointOutput(exact, graph, blueprint.ports) {
              case Ok(output): return Ok(output);
              case Err(e):
                if (!needsDocument(effectiveSource))
                  return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
            }
          }
        }
        if (!needsDocument(effectiveSource)) {
          lowered = switch FeatureGraphLowerer.tryLowerSource(effectiveSource, null, null, options.importedMeshes) {
            case Ok(l): l;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
          };
        }
    }

    if (lowered != null) {
      final batchOut = compileFeatureGraphBatch({
        componentId: blueprint.componentId,
        features: lowered.features,
        ports: blueprint.ports,
        tagPrefix: lowered.tagPrefix,
        explicitOutputId: lowered.outputFeatureId,
        importedMeshes: lowered.importedMeshes,
        importedShapesByKey: preloadedImports?.shapesByKey
      })?;
      return Ok({
        part: batchOut.part,
        document: null,
        mmPerUnit: 1.0,
        featuresById: Map(),
        exportedFeatureShapes: batchOut.exportedById,
        finalFeatureIds: batchOut.finalFeatureIds
      });
    }

    final docSource = fallbackSource;
    if (docSource == null) {
      return Err('Blueprint "${blueprint.componentId}" produced no part geometry');
    }
    return switch DocumentHxon.parse(docSource, null, null, null, null, assetStore) {
      case Ok(document): Ok(documentOutput(document));
      case Err(e): Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
    };
  }

  /**
   * Whether a part the checkpoints cannot give its threads goes to `DocumentHxon`, as the plain batch carries none. Sheet
   * metal stays on the FeatureGraph: the document here has no extension that evaluates it.
   */
  static function needsDocument(source:String):Bool {
    return switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(opened):
        final part = opened.value;
        part.sheetBase.length == 0 && part.body.all(body -> body.sheetBase.length == 0)
          && HxonThreadAttributes.required(part);
      case Err(_): false;
    };
  }

  /** The corners of a shape's bounds, which stand in for its mesh where only its extent is needed. */
  static function boundsMesh(key:String, shape:Shape):FeatureGraphImportedMesh {
    final bounds = shape.bounds();
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    final x0 = lo.get_x();
    final y0 = lo.get_y();
    final z0 = lo.get_z();
    final x1 = hi.get_x();
    final y1 = hi.get_y();
    final z1 = hi.get_z();
    final corners:Array<Float> = [
      x0, y0, z0, x1, y0, z0, x0, y1, z0, x1, y1, z0,
      x0, y0, z1, x1, y0, z1, x0, y1, z1, x1, y1, z1
    ];
    return FeatureGraphImportedMesh(key, corners, []);
  }

  /** Replaces each feature that only `provider` can build by an import of the solid it returns. */
  static function buildExternalFeatures(componentId:String, features:ReadonlyArray<BlueprintFeature>,
      provider:ExternalFeatureProvider):Result<ExternalFeatureShapes, String> {
    final next:Array<BlueprintFeature> = [];
    final meshes:Array<FeatureGraphImportedMesh> = [];
    final boundsByKey = Map<String, FeatureGraphImportedMesh>();
    final shapesByKey = Map<String, Shape>();
    final ownedShapes:Array<Shape> = [];
    var committed = false;
    defer {
      if (!committed) {
        for (shape in ownedShapes) shape.close();
      }
    }
    for (feature in features) {
      if (FeatureGraphProgram.encodes(feature.kind)) {
        next.push(feature);
        continue;
      }
      final inputs = switch feature.fields.get("inputs") {
        case Record(fields): fields;
        default: Map<String, Value>();
      };
      final part = try provider(feature, inputs) catch (error:Exception) {
        return Err('Blueprint "$componentId" feature "${feature.id}" (${feature.kind}): ${error.message}');
      };
      if (part == null) {
        next.push(feature);
        continue;
      }
      final key = 'external#${meshes.length}';
      ownedShapes.push(part.shape);
      // Only the shape goes into the graph; the history that made it does not.
      part.operation?.close();
      final bounds = boundsMesh(key, part.shape);
      shapesByKey.set(key, part.shape);
      boundsByKey.set(key, bounds);
      next.push(BlueprintFeature(feature.id, "import_mesh", ["meshIndex" => Number(meshes.length, "")]));
      meshes.push(bounds);
    }
    committed = true;
    return Ok({
      features: next,
      meshes: meshes,
      imports: PreloadedImportShapes(boundsByKey, shapesByKey, ownedShapes)
    });
  }

  /**
   * The part run on the FeatureGraph with the names `DocumentHxon` gives: for every feature or, failing that, for those
   * that have them, so a hole keeps its name when a sweep is added. Null when some feature needs the document or the
   * plain batch.
   */
  static function lowerNamed(source:String,
      options:CheckpointOptions):Result<Null<FeatureGraphCheckpoints>, String> {
    final hxon = switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(opened): opened;
      case Err(_): return Ok(null);
    };
    for (everyName in [true, false]) {
      final checkpoints = FeatureGraphCheckpoints.lower(hxon.binding, {
        documentNames: everyName,
        attachesThreads: true,
        allBodies: options.allBodies,
        importedMeshes: options.importedMeshes,
        importedShapes: options.importedShapes
      });
      // Features without names of their own, such as a sweep, take a curved sketch as short edges.
      if (checkpoints.graph != null && (everyName || checkpoints.hasStraightSketches())
        && checkpoints.finish().isOk()) {
        return Ok(checkpoints);
      }
      checkpoints.close();
    }
    return Ok(null);
  }

  static function checkpointOutput(checkpoints:FeatureGraphCheckpoints, graph:LoweredFeatureGraph,
      ports:ReadonlyArray<BlueprintPort>):Result<CompiledPartOutput, String> {
    final outputId = graph.outputFeatureId;
    final outputs = [for (body in graph.bodies) if (outputId == null || body.featureId == outputId) body.featureId];
    if (outputs.length == 0) return Err("The part has no output body");
    final solids:Array<Shape> = [];
    defer {
      for (solid in solids) solid.close();
    }
    for (body in graph.bodies) {
      if (!outputs.contains(body.featureId)) continue;
      final selected = try graph.forBody(body.name);
      solids.push(try checkpoints.threaded(try checkpoints.shape(body.featureId), selected.features));
    }
    final finalFeatureIds = Map<String, Bool>();
    final featureShapes = Map<String, Shape>();
    for (port in ports) {
      if (port.anchor is TopologyAnchor(target)) {
        final id = target.feature;
        if (outputs.length == 1 && id == outputs[0]) {
          finalFeatureIds.set(id, true);
        } else if (!featureShapes.exists(id)) {
          if (checkpoints.shape(id) is Ok(shape)) featureShapes.set(id, shape.cloneShape());
        }
      }
    }
    return Ok({
      part: Part(solids.length == 1 ? solids[0].cloneShape() : Shape.compound(solids)),
      document: null,
      mmPerUnit: 1.0,
      featuresById: Map(),
      exportedFeatureShapes: featureShapes,
      finalFeatureIds: finalFeatureIds
    });
  }

  static function documentOutput(docHxon:DocumentHxon):CompiledPartOutput {
    final featuresById = Map<String, Feature>();
    for (step in docHxon.timeline()) {
      final feat = docHxon.featureByBlockId(step.id);
      if (feat != null) featuresById.set(step.id, feat);
    }
    return {
      part: Part(docHxon.result().cloneShape()),
      document: docHxon.document,
      mmPerUnit: LengthUnit.metresPerUnit(docHxon.part.length_unit) * 1000.0,
      featuresById: featuresById,
      exportedFeatureShapes: Map(),
      finalFeatureIds: Map()
    };
  }

  internal static function buildFeatureGraphOps(componentId:String,
      features:ReadonlyArray<BlueprintFeature>,
      tagPrefix:String,
      explicitOutputId:Null<String>,
      circularSegments:Int = 0,
      ?importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>,
      useImportedShapes:Bool = false):Result<MarshaledFeatureGraph, String> {
    final program = try FeatureGraphProgram.fromFeatures(features, circularSegments, tagPrefix, explicitOutputId,
      componentId, importedMeshes);
    return Ok(FeatureGraph.marshal(program, useImportedShapes));
  }

  static function compileFeatureGraphBatch(req:BatchCompileRequest):Result<{
    part:Part,
    exportedById:Map<String, Shape>,
    finalFeatureIds:Map<String, Bool>
  }, String> {
    final componentId = req.componentId;
    final importedMeshes = req.importedMeshes;
    final importedShapesByKey = req.importedShapesByKey;
    final useImportedShapes = importedShapesByKey != null && importedMeshes != null && importedMeshes.length > 0;
    final built = try buildFeatureGraphOps(componentId, req.features, req.tagPrefix, req.explicitOutputId, 0,
      importedMeshes, useImportedShapes);
    final ops = built.ops;
    final tags = built.tags;
    final idToOpIndex = built.idToOpIndex;
    final consumed = built.consumed;
    final outputOpIndex = built.outputOpIndex;

    final importShapeRefs = if (useImportedShapes && importedShapesByKey != null && importedMeshes != null) {
      try FeatureGraph.importRefs(componentId, importedMeshes, importedShapesByKey);
    } else {
      [];
    };

    var soleFinalOpIndex = outputOpIndex;
    if (soleFinalOpIndex < 0) {
      var unconsumedCount = 0;
      var candidate = -1;
      for (i in 0...ops.length) {
        if (!consumed.exists(i)) {
          unconsumedCount++;
          candidate = i;
        }
      }
      soleFinalOpIndex = unconsumedCount == 1 ? candidate : -1;
    }

    // Collect only the unique non-final feature indices needed for TopologyAnchor ports.
    final exportIds:Array<String> = [];
    final exportIndices:Array<Int> = [];
    final seenExports = Map<String, Bool>();
    final finalFeatureIds = Map<String, Bool>();
    for (bpPort in req.ports) {
      if (bpPort.anchor is TopologyAnchor(target)) {
        if (target.feature != "") {
          final idx = idToOpIndex.get(target.feature);
          if (idx != null) {
            if (idx == soleFinalOpIndex) {
              finalFeatureIds.set(target.feature, true);
            } else if (!seenExports.exists(target.feature)) {
              seenExports.set(target.feature, true);
              exportIds.push(target.feature);
              exportIndices.push(idx);
            }
          }
        }
      }
    }

    final featureTags = tags.join("\n");
    final hasTables = built.profileLoops.length > 0 || built.pathXyz.length > 0;
    try {
      if (exportIndices.length == 0) {
        final handle = if (importShapeRefs.length > 0) {
          CadKit.featureGraphExecuteWithInputsChecked(ops, built.profileXy, built.profileLoops,
            built.pathXyz, importShapeRefs, featureTags, outputOpIndex, 0);
        } else if (hasTables) {
          CadKit.featureGraphExecuteWithProfilesChecked(ops, built.profileXy, built.profileLoops,
            built.pathXyz, featureTags, outputOpIndex, 0);
        } else {
          CadKit.featureGraphExecuteChecked(ops, featureTags, outputOpIndex, 0);
        };
        return Ok({
          part: Part(Shape.fromOwnedHandle(handle)),
          exportedById: Map(),
          finalFeatureIds: finalFeatureIds
        });
      }

      final batch = FeatureGraph.executeBatch(built, importShapeRefs, outputOpIndex, exportIndices);
      defer batch.close();
      final resultShape = Shape.fromOwnedHandle(CadKit.featureBatchResultShapeChecked(batch.borrow()));
      final exportedById = Map<String, Shape>();
      try {
        for (i in 0...exportIds.length) {
          final expHandle = CadKit.featureBatchExportShapeAtChecked(batch.borrow(), i);
          exportedById.set(exportIds[i], Shape.fromOwnedHandle(expHandle));
        }
        return Ok({
          part: Part(resultShape),
          exportedById: exportedById,
          finalFeatureIds: finalFeatureIds
        });
      } catch (error:Exception) {
        resultShape.close();
        for (s in exportedById) s.close();
        return Err('FeatureGraph "$componentId" compile failed: ${error.message}');
      }
    } catch (error:Exception) {
      return Err('FeatureGraph "$componentId" compile failed: ${error.message}');
    }
  }
}
