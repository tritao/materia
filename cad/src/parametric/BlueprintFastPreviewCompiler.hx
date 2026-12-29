package materia.cad.parametric;

import materia.cad.Mesh;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.PartBodySource;
import materia.component.ComponentRegistry;
import materia.project.authoring.PurePartComponent;
import std.collections.ReadonlyArray;
import std.expression.Units;

private typedef FastPreviewRequest = {
  componentId:String,
  version:String,
  hash:String,
  features:ReadonlyArray<BlueprintFeature>,
  tagPrefix:String,
  explicitOutputId:Null<String>,
  circularSegments:Int,
  strictBrepOps:Bool,
  ?importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>
}

/** What every level of one recursive fast preview shares. */
internal typedef FastPreviewContext = {
  registry:Null<ComponentRegistry>,
  circularSegments:Int,
  strictBrepOps:Bool,
  assetStore:Null<AssetStore>,
  inPassCache:Map<String, FastPreviewMesh>
}

/** Manifold fast previews: lowering, recursive sub-assembly instancing and the native mesh runs. */
internal class BlueprintFastPreviewCompiler {
  internal static function compileFastPreviewInternal(blueprint:Blueprint, ctx:FastPreviewContext, maxDepth:Int,
      activeStack:Array<String>):Result<FastPreviewMesh, String> {
    final registry = ctx.registry;
    final circularSegments = ctx.circularSegments;
    final strictBrepOps = ctx.strictBrepOps;
    final assetStore = ctx.assetStore;
    final inPassCache = ctx.inPassCache;
    if (maxDepth < 0)
      return Err('Blueprint "${blueprint.componentId}" exceeded maximum SubAssembly recursion depth');
    final componentKey = blueprint.componentId + "@" + blueprint.version;
    if (activeStack.contains(componentKey)) {
      final cyclePath = activeStack.concat([componentKey]).join(" -> ");
      return Err('Circular SubAssembly reference detected: $cyclePath');
    }
    if (blueprint.hasErrors()) {
      final messages = [for (f in blueprint.findings) if (f.severity == Error) f.describe()];
      return Err('Blueprint "${blueprint.componentId}" has validation errors: ' + messages.join("; "));
    }

    final hash = blueprint.hash();
    final cached = inPassCache.get(hash);
    if (cached != null) return Ok(cached);

    switch blueprint.body {
      case Part(partSource):
        final lowered = lowerPartForFastPreview(blueprint, partSource, assetStore)?;
        final result = try executeManifoldFastPreview({
          componentId: blueprint.componentId,
          version: blueprint.version,
          hash: hash,
          features: lowered.features,
          tagPrefix: lowered.tagPrefix,
          explicitOutputId: lowered.outputFeatureId,
          circularSegments: circularSegments,
          strictBrepOps: strictBrepOps,
          importedMeshes: lowered.importedMeshes
        });
        inPassCache.set(hash, result);
        return Ok(result);

      case SubAssembly(childSpecs):
        if (registry == null) {
          return Err('Blueprint "${blueprint.componentId}" SubAssembly requires compileFastPreviewMeshWithRegistry(...)');
        }
        if (childSpecs.length == 0) {
          return Err('SubAssembly blueprint "${blueprint.componentId}" has no children');
        }
        final nextStack = activeStack.concat([componentKey]);
        final seenChildIds = Map<String, Bool>();
        final items:Array<{
          mesh:Mesh,
          ox:Float,
          oy:Float,
          oz:Float,
          xx:Float,
          xy:Float,
          xz:Float,
          yx:Float,
          yy:Float,
          yz:Float,
          zx:Float,
          zy:Float,
          zz:Float
        }> = [];
        var totalVolume = 0.0;
        var totalTriangles = 0;
        var totalSkipped = 0;
        var allWatertight = true;

        for (child in childSpecs) {
          if (child.id.trim() == "") {
            return Err('SubAssembly "${blueprint.componentId}" contains a child with an empty id');
          }
          if (seenChildIds.exists(child.id)) {
            return Err('SubAssembly "${blueprint.componentId}" has duplicate child id "${child.id}"');
          }
          seenChildIds.set(child.id, true);
          if (!child.pose.isValid()) {
            return Err('SubAssembly "${blueprint.componentId}" child "${child.id}" has an invalid pose');
          }
          final descriptor = switch PurePartComponent.resolveReference(registry, child.componentId, child.version) {
            case Ok(d): d;
            case Err(e): return Err('SubAssembly "${blueprint.componentId}" child "${child.id}": $e');
          };
          final childBp = switch descriptor.build(child.inputs) {
            case Ok(bp): bp;
            case Err(e): return Err('SubAssembly "${blueprint.componentId}" child "${child.id}" build failed: $e');
          };
          final childPreview = compileFastPreviewInternal(childBp, ctx, maxDepth - 1, nextStack)?;
          final p = child.pose;
          items.push({
            mesh: childPreview.mesh,
            ox: p.ox,
            oy: p.oy,
            oz: p.oz,
            xx: p.xx,
            xy: p.xy,
            xz: p.xz,
            yx: p.yx,
            yy: p.yy,
            yz: p.yz,
            zx: p.zx,
            zy: p.zy,
            zz: p.zz
          });
          totalVolume += childPreview.volume;
          totalTriangles += childPreview.triangleCount;
          totalSkipped += childPreview.skippedBrepOps;
          if (!childPreview.watertight) allWatertight = false;
        }

        final merged = Mesh.mergeTransformed(items);
        final combined = FastPreviewMesh(blueprint.componentId, blueprint.version, hash, merged.mesh,
          merged.bounds, totalVolume, totalTriangles, totalSkipped, allWatertight);
        inPassCache.set(hash, combined);
        return Ok(combined);
    }
  }

  static function lowerPartForFastPreview(blueprint:Blueprint, partSource:PartBodySource,
      assetStore:Null<AssetStore>):Result<LoweredFeatureGraph, String> {
    return switch partSource {
      case Features(features):
        Ok(LoweredFeatureGraph(features, null, "bp-"));
      case HxonSource(_documentId, source, params, bodyName):
        final effectiveSource = switch PartComponent.applyParams(source, params) {
          case Ok(s): s;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
        };
        final importedBySha = if (blueprint.assets.length > 0 || effectiveSource.contains("import")) {
          try preloadImportedMeshes(effectiveSource, assetStore);
        } else {
          null;
        };
        final importedShapes = if (importedBySha != null && effectiveSource.contains("constrained")) {
          try BlueprintPartBodyCompiler.preloadImportedShapes(effectiveSource, assetStore);
        } else {
          null;
        };
        defer importedShapes?.close();
        final lowered = switch FeatureGraphLowerer.tryLowerSourceForPreview(effectiveSource, {
          allBodies: bodyName != null,
          importedMeshes: importedBySha,
          importedShapes: importedShapes?.shapesByKey
        }) {
          case Ok(l): l;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
        };
        if (lowered == null) {
          return Err('Blueprint "${blueprint.componentId}" HxonPart uses B-Rep operations outside the fast-preview FeatureGraph subset');
        }
        bodyName == null ? Ok(lowered) : lowered.forBody(bodyName)
          .mapErr(reason -> 'Blueprint "${blueprint.componentId}": $reason');
    };
  }

  static function preloadImportedMeshes(source:String,
      assetStore:Null<AssetStore>):Result<Null<Map<String, FeatureGraphImportedMesh>>, String> {
    final hxon = switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(doc): doc;
      case Err(_): return Ok(null);
    };
    final part = hxon.value;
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
    final byKey = Map<String, FeatureGraphImportedMesh>();
    for (imp in activeImports) {
      final sha = imp.sha256.trim().toLowerCase();
      final key = imp.solid >= 0 ? '$sha#${imp.solid}' : sha;
      if (byKey.exists(key)) continue;
      final mesh = try store.loadTessellatedMesh(imp.asset, sha, imp.format, imp.solid);
      byKey.set(key, mesh);
      if (imp.solid < 0) byKey.set(sha, mesh);
    }
    return Ok(byKey);
  }

  internal static function executeManifoldFastPreview(req:FastPreviewRequest):Result<FastPreviewMesh, String> {
    final componentId = req.componentId;
    final version = req.version;
    final hash = req.hash;
    final circularSegments = req.circularSegments;
    final built = try BlueprintPartBodyCompiler.buildFeatureGraphOps(componentId, req.features, req.tagPrefix,
      req.explicitOutputId,
      circularSegments, req.importedMeshes);
    try {
      final out = FeatureGraph.executeManifold(built, built.outputOpIndex, circularSegments, req.strictBrepOps);
      return Ok(FastPreviewMesh(componentId, version, hash, out.mesh, out.bounds, out.volume, out.triangleCount,
        out.skippedBrepOps, out.watertight));
    } catch (error:Exception) {
      return Err('Blueprint "$componentId" fast-preview mesh failed: ${error.message}');
    }
  }

  internal static function prepareLoweredFastPreview(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<PreparedManifoldGraph, String> {
    final built = try BlueprintPartBodyCompiler.buildFeatureGraphOps(componentId, lowered.features, lowered.tagPrefix,
      lowered.outputFeatureId,
      circularSegments, lowered.importedMeshes);
    final flags = strictBrepOps ? FeatureGraph.STRICT_BREP_OPS : 0;
    return Ok(PreparedManifoldGraph({
      componentId: componentId,
      version: "preview",
      hash: componentId,
      ops: built.ops,
      idToOpIndex: built.idToOpIndex,
      profileXy: built.profileXy,
      profileLoops: built.profileLoops,
      pathXyz: built.pathXyz,
      inputMeshXyz: built.inputMeshXyz,
      inputMeshIndices: built.inputMeshIndices,
      outputOpIndex: built.outputOpIndex,
      flags: flags
    }));
  }
}
