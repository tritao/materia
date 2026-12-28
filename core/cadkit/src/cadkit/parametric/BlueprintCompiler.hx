package cadkit.parametric;

import cadkit.ElementNames;
import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.TopologyResolution.ResolutionMethod;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.Blueprint.PartBodySource;
import componentkit.Blueprint.PortAnchor;
import componentkit.Blueprint.TopologyKind;
import componentkit.Blueprint.TopologySelector;
import componentkit.ComponentRegistry;
import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import spatialkit.LengthUnit;
import std.collections.ReadonlyArray;
import std.expression.Units;
import std.expression.Value;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** How a `TopologyAnchor` found its element (plans/TOPOLOGICAL_NAMING.md, TN-D9). */
enum TopologyAnchorStatus {
  /** The one element with the stored name. */
  ResolvedExact;
  /** The element that absorbed the named one in a merge. */
  ResolvedAlias;
  /** The one piece or ancestor of the named element, or the one its hints single out. */
  ResolvedRelative;
  /** A geometric, intent or index selector, or a stored name that is gone and whose exact geometry is still there. */
  ResolvedGeometric;
  /** The name fits several elements and nothing tells them apart; `candidates` are their `ElementNames.label`s. */
  Ambiguous(candidates:Array<String>);
  /** The selector selects no single element. */
  Missing;
}

/** What a `TopologyAnchor` resolved to: a frame in the shape's units, or null and why. */
struct TopologyAnchorResolution {
  public final status:TopologyAnchorStatus;
  public final frame:Null<AssemblyFrame>;
  /** Empty when resolved. */
  public final problem:String;
}

/** Concrete 3D frame of a resolved `BlueprintPort` (in millimetres). */
struct ResolvedPort {
  public final name:String;
  public final kind:String;
  public final pose:BlueprintPose;
  public final frame:AssemblyFrame;
  public final metadata:Map<String, Value>;
  /** How a `TopologyAnchor` port found its element; null for a `DatumFrame` port. */
  public final resolution:Null<TopologyAnchorStatus>;
}

/** Inputs used to construct a `CompiledBlueprint`. */
typedef CompiledBlueprintData = {
  componentId:String,
  version:String,
  blueprintHash:String,
  part:Part,
  document:Null<Document>,
  ports:Map<String, ResolvedPort>,
  facets:ReadonlyArray<BlueprintFacet>,
  ?children:Map<String, CompiledBlueprint>
}

/** Materialized CadKit solid and resolved 3D port frames for a compiled `Blueprint`. */
class CompiledBlueprint implements std.Disposable {
  public final componentId:String;
  public final version:String;
  public final blueprintHash:String;
  public final part:Part;
  public final document:Null<Document>;
  public final ports:Map<String, ResolvedPort>;
  public final facets:ReadonlyArray<BlueprintFacet>;
  public final children:Map<String, CompiledBlueprint>;

  public function new(data:CompiledBlueprintData) {
    this.componentId = data.componentId;
    this.version = data.version;
    this.blueprintHash = data.blueprintHash;
    this.part = data.part;
    this.document = data.document;
    this.ports = data.ports;
    this.facets = data.facets;
    this.children = data.children ?? Map();
  }

  public function port(name:String):Null<ResolvedPort> return ports.get(name);

  public function frame(name:String):Null<AssemblyFrame> {
    final p = ports.get(name);
    return p?.frame;
  }

  public function pose(name:String):Null<BlueprintPose> {
    final p = ports.get(name);
    return p?.pose;
  }

  public function close():Void {
    part.close();
    if (document != null && !document.isClosed()) document.close();
    for (child in children) child.close();
  }

  public function dispose():Void close();
}

/** Optional asset store, recursion depth, and cache for `BlueprintCompiler.compileAssembly`. */
typedef CompileAssemblyOptions = {
  ?assetStore:AssetStore,
  ?maxDepth:Int,
  ?cache:CompiledBlueprintCache
}

/**
 * Materialized CadKit compound solid, per-occurrence compiled parts, Stage-2 resolved
 * `EvaluatedAssembly`, and world-space `ResolvedPort` frames produced by `BlueprintCompiler.compileAssembly`.
 */
class CompiledBlueprintAssembly implements std.Disposable {
  public function new(public final assembly:EvaluatedAssembly, public final part:Part,
      public final children:Map<String, CompiledBlueprint>, public final ports:Map<String, ResolvedPort>) {}

  public function occurrence(id:String):Null<CompiledBlueprint> return children.get(id);

  public function port(name:String):Null<ResolvedPort> return ports.get(name);

  public function close():Void {
    part.close();
    for (child in children) child.close();
  }

  public function dispose():Void close();
}

/** Fast-preview watertight triangle mesh and summary produced by the Manifold
    FeatureGraph backend in one native call with zero OCCT shape allocations. */
struct FastPreviewMesh {
  public final componentId:String;
  public final version:String;
  public final blueprintHash:String;
  public final mesh:Mesh;
  public final bounds:CadKit.Bounds;
  public final volume:Float;
  public final triangleCount:Int;
  public final skippedBrepOps:Int;
  public final watertight:Bool;
}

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

private typedef FastPreviewContext = {
  registry:Null<ComponentRegistry>,
  circularSegments:Int,
  strictBrepOps:Bool,
  assetStore:Null<AssetStore>,
  inPassCache:Map<String, FastPreviewMesh>
}

private typedef PreloadedImportShapes = {
  boundsByKey:Map<String, FeatureGraphImportedMesh>,
  shapesByKey:Map<String, Shape>,
  ownedShapes:Array<Shape>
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

private typedef CompiledPartOutput = {
  part:Part,
  document:Null<Document>,
  mmPerUnit:Float,
  featuresById:Map<String, Feature>,
  exportedFeatureShapes:Map<String, Shape>,
  finalFeatureIds:Map<String, Bool>
}

/**
 * Compiles pure-data ADR-006 `Blueprint`s (`Part` — `Features` or `HxonSource` — or recursive
 * `SubAssembly`) into CadKit B-rep solids (`Part`) and resolves all `BlueprintPort`s (`DatumFrame`
 * and `TopologyAnchor`) into concrete 3D frames.
 */
class BlueprintCompiler {
  static inline final FLAG_STRICT_BREP_OPS = 2;

  /** Compile a single-part `Blueprint` into a CadKit `Part` and concrete 3D port frames. */
  public static function compile(blueprint:Blueprint,
      ?assetStore:AssetStore):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, null, assetStore, 16, [], Map(), null);
  }

  /**
   * Compile a `FeatureGraph` or lowerable `HxonPart` `Blueprint` directly into a watertight
   * preview `Mesh` via the Manifold native backend in a single FFI call. When the `.part.hxon`
   * contains `import` blocks, `assetStore` resolves and caches each imported solid's watertight
   * mesh by `sha256` (so subsequent parameter-drag ticks run at 60fps with zero OCCT calls).
   *
   * `circularSegments`: segment count for cylinders, holes, and spheres (`0` uses default 64).
   * `strictBrepOps`: when `true`, fails on B-Rep-only ops (`fillet`/`chamfer`); when `false`
   * (default), skips them in fast-preview mode and reports the count in `skippedBrepOps`.
   */
  public static function compileFastPreviewMesh(blueprint:Blueprint, circularSegments:Int = 0,
      strictBrepOps:Bool = false, ?assetStore:AssetStore):Result<FastPreviewMesh, String> {
    return compileFastPreviewInternal(blueprint, {
      registry: null,
      circularSegments: circularSegments,
      strictBrepOps: strictBrepOps,
      assetStore: assetStore,
      inPassCache: Map()
    }, 16, []);
  }

  /**
   * Compile any `FeatureGraph`, lowerable `HxonPart`, or recursive `SubAssembly` `Blueprint`
   * (resolved via `registry`) directly into a combined Manifold `FastPreviewMesh`. Identical
   * child blueprint hashes within the same sub-assembly are compiled once and instanced at each
   * child's rigid `BlueprintPose`.
   */
  public static function compileFastPreviewMeshWithRegistry(blueprint:Blueprint, registry:ComponentRegistry,
      circularSegments:Int = 0, strictBrepOps:Bool = false, maxDepth:Int = 16,
      ?assetStore:AssetStore):Result<FastPreviewMesh, String> {
    return compileFastPreviewInternal(blueprint, {
      registry: registry,
      circularSegments: circularSegments,
      strictBrepOps: strictBrepOps,
      assetStore: assetStore,
      inPassCache: Map()
    }, maxDepth, []);
  }

  static function compileFastPreviewInternal(blueprint:Blueprint, ctx:FastPreviewContext, maxDepth:Int,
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
          final descriptor = switch registry.resolve(child.componentId, child.version) {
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
      case HxonSource(_documentId, source, params):
        final effectiveSource = switch PartComponent.applyParams(source, params) {
          case Ok(s): s;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
        };
        final importedBySha = if (blueprint.assets.length > 0 || effectiveSource.contains("import")) {
          try preloadImportedMeshes(effectiveSource, assetStore);
        } else {
          null;
        };
        final lowered = switch FeatureGraphLowerer.tryLowerSourceWithSolvedSketches(effectiveSource, null, 32,
          importedBySha, assetStore) {
            case Ok(l): l;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
          };
        if (lowered == null) {
          return Err('Blueprint "${blueprint.componentId}" HxonPart uses B-Rep operations outside the fast-preview FeatureGraph subset');
        }
        Ok(lowered);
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

  static function isGeometricOrIndexSelector(selector:String):Bool {
    final s = selector.trim();
    if (s == "") return false;
    if (stripPrefix(s, "index:") != null) return true;
    final lower = s.toLowerCase();
    if (lower == "cylinder" || lower.startsWith("cylinder:")) return true;
    if (lower == "circle" || lower.startsWith("circle:")) return true;
    if (lower == "line" || lower.startsWith("line:")) return true;
    final normalized = normalizeFaceAlias(s);
    return parseDirectionSelector(stripPrefix(normalized, "plane:") ?? normalized) != null;
  }

  static function hasElementNamePort(ports:ReadonlyArray<BlueprintPort>):Bool {
    for (p in ports) {
      if (p.anchor is TopologyAnchor(target)) {
        final s = target.selector.trim();
        if (s != "" && !isGeometricOrIndexSelector(s)) return true;
      }
    }
    return false;
  }

  static function preloadImportedShapes(source:String,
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
      final bb = target.bounds();
      final lo = bb.get_min();
      final hi = bb.get_max();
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
      final stubMesh = FeatureGraphImportedMesh(key, corners, []);
      boundsByKey.set(key, stubMesh);
      shapesByKey.set(key, target);
      if (imp.solid < 0) {
        boundsByKey.set(sha, stubMesh);
        shapesByKey.set(sha, target);
      }
    }
    committed = true;
    return Ok({boundsByKey: boundsByKey, shapesByKey: shapesByKey, ownedShapes: ownedShapes});
  }

  /**
   * Compile an already-lowered `LoweredFeatureGraph` (such as from a live-drag `.part.hxon`
   * candidate) directly into a watertight Manifold `FastPreviewMesh` in one native FFI call.
   */
  public static function compileLoweredFastPreviewMesh(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<FastPreviewMesh, String> {
    return executeManifoldFastPreview({
      componentId: componentId,
      version: "preview",
      hash: componentId,
      features: lowered.features,
      tagPrefix: lowered.tagPrefix,
      explicitOutputId: lowered.outputFeatureId,
      circularSegments: circularSegments,
      strictBrepOps: strictBrepOps,
      importedMeshes: lowered.importedMeshes
    });
  }

  /**
   * Build a reusable `PreparedManifoldGraph` command buffer from a lowered `.part.hxon` graph so
   * interactive drags can mutate scalar op slots in-place without re-parsing or re-lowering HXON.
   */
  public static function prepareLoweredFastPreview(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<PreparedManifoldGraph, String> {
    final built = try buildFeatureGraphOps(componentId, lowered.features, lowered.tagPrefix, lowered.outputFeatureId,
      circularSegments, lowered.importedMeshes);
    final flags = strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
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

  static function executeManifoldFastPreview(req:FastPreviewRequest):Result<FastPreviewMesh, String> {
    final componentId = req.componentId;
    final version = req.version;
    final hash = req.hash;
    final circularSegments = req.circularSegments;
    final built = try buildFeatureGraphOps(componentId, req.features, req.tagPrefix, req.explicitOutputId,
      circularSegments, req.importedMeshes);
    final flags = req.strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
    try {
      if (built.inputMeshXyz.length > 0 && built.inputMeshIndices.length > 0) {
        final opts = CadKit.FeatureMeshOptions();
        opts.set_outputOpIndex(built.outputOpIndex);
        opts.set_flags(flags);
        opts.set_circularSegments(circularSegments);
        opts.set_reserved(0);
        final out = CadKit.featureGraphExecuteManifoldMeshWithInputsChecked(built.ops, built.profileXy,
          built.profileLoops, built.pathXyz, built.inputMeshXyz, built.inputMeshIndices, opts);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
          summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
          summary.get_watertight() != 0));
      }
      if (built.profileLoops.length == 0 && built.pathXyz.length == 0) {
        final out = CadKit.featureGraphExecuteManifoldMeshChecked(built.ops, built.outputOpIndex, flags,
          circularSegments);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
          summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
          summary.get_watertight() != 0));
      }
      final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(built.ops, built.profileXy,
        built.profileLoops, built.pathXyz, built.outputOpIndex, flags, circularSegments);
      defer out.out_mesh.close();
      final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
      final summary = out.out_summary;
      return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
        summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
        summary.get_watertight() != 0));
    } catch (error:Exception) {
      return Err('Blueprint "$componentId" fast-preview mesh failed: ${error.message}');
    }
  }

  /** Compile any `Blueprint` (including recursive `SubAssembly` trees resolved via `registry`)
      into a CadKit `Part` and concrete 3D port frames. Identical child blueprint hashes within a
      `SubAssembly` compile once and clone via `Shape.cloneShape()`; when `cache` is provided,
      already-cached child solids are cloned directly with zero OCCT recompiles. */
  public static function compileWithRegistry(blueprint:Blueprint, registry:ComponentRegistry,
      ?assetStore:AssetStore, maxDepth:Int = 16,
      ?cache:CompiledBlueprintCache):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, registry, assetStore, maxDepth, [], Map(), cache);
  }

  /**
   * Two-stage assembly compiler:
   * 1. Compiles each resolved occurrence's `Blueprint` (resolving all `TopologyAnchor` ports into
   *    concrete local 3D `BlueprintPose`s via OCCT B-Rep geometry).
   * 2. When `assembly.pendingTopologyMates.length > 0`, calls `assembly.resolveWithPortFrames(...)`
   *    so rigid, kinematic, and geometric mates on B-Rep `face`/`edge`/`axis`/`vertex` ports snap
   *    every occurrence to its exact Stage-2 solved pose.
   * 3. Transforms each compiled part solid by its final solved pose into a compound `Part` and
   *    publishes world-space occurrence and promoted assembly ports with zero OCCT handle leaks.
   */
  public static function compileAssembly(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      ?options:CompileAssemblyOptions):Result<CompiledBlueprintAssembly, String> {
    if (assembly.resolved.length == 0) {
      return Err('EvaluatedAssembly "${assembly.name}" has no resolved occurrences');
    }
    final assetStore = options?.assetStore;
    final maxDepth = options?.maxDepth ?? 16;
    final externalCache = options?.cache;

    final compiledChildren = Map<String, CompiledBlueprint>();
    final inPassPrototypes = Map<String, CompiledBlueprint>();
    final resolvedLocalPorts = Map<String, Map<String, BlueprintPose>>();
    final transformedShapes:Array<Shape> = [];

    function closeOwned():Void {
      for (child in compiledChildren) child.close();
    }

    defer {
      for (shape in transformedShapes) shape.close();
    }

    try {
      for (occ in assembly.resolved) {
        final bp = occ.blueprint;
        if (bp == null) {
          closeOwned();
          return Err('EvaluatedAssembly "${assembly.name}" occurrence "${occ.id}" has no blueprint');
        }
        final childHash = occ.hash ?? bp.hash();
        final proto = inPassPrototypes.get(childHash);
        final cachedChild = (proto == null || proto.part.shape.isClosed()) && externalCache != null
          ? externalCache.get(childHash) : null;
        final childCompiled:CompiledBlueprint = if (proto != null && !proto.part.shape.isClosed()) {
          CompiledBlueprintCache.cloneCompiled(proto);
        } else if (cachedChild != null && !cachedChild.isClosed()) {
          final cloned = cachedChild.cloneCompiled();
          externalCache?.recordHits(1);
          inPassPrototypes.set(childHash, cloned);
          cloned;
        } else {
          final compiled = switch compileInternal(bp, registry, assetStore, maxDepth, [], inPassPrototypes,
            externalCache) {
              case Ok(c): c;
              case Err(e):
                closeOwned();
                return Err('Occurrence "${occ.id}" ("${occ.componentId}"): $e');
            };
          inPassPrototypes.set(childHash, compiled);
          compiled;
        };
        compiledChildren.set(occ.id, childCompiled);

        final localPorts = Map<String, BlueprintPose>();
        for (portName => rp in childCompiled.ports) localPorts.set(portName, rp.pose);
        resolvedLocalPorts.set(occ.id, localPorts);
      }

      final finalAssembly = if (assembly.pendingTopologyMates.length > 0) {
        switch assembly.resolveWithPortFrames(resolvedLocalPorts) {
          case Ok(solved): solved;
          case Err(reason):
            closeOwned();
            return Err('EvaluatedAssembly "${assembly.name}" Stage-2 topology mate solve failed: $reason');
        }
      } else {
        assembly;
      };

      final worldPorts = Map<String, ResolvedPort>();
      for (occ in finalAssembly.resolved) {
        final childCompiled = compiledChildren.get(occ.id);
        if (childCompiled == null) continue;
        if (!occ.pose.isValid()) {
          closeOwned();
          return Err('EvaluatedAssembly "${assembly.name}" occurrence "${occ.id}" has an invalid solved pose');
        }
        final occFrame = poseToFrame(occ.pose);
        final placedShape = PlacementFrames.fromAssemblyFrame(occFrame).location.apply(childCompiled.part.shape);
        transformedShapes.push(placedShape);

        for (portName => childPort in childCompiled.ports) {
          final worldFrame = AssemblyFrames.compose(occFrame, childPort.frame);
          final worldPose = frameToPose(worldFrame);
          final qualifiedName = occ.id + "." + portName;
          worldPorts.set(qualifiedName,
            ResolvedPort(qualifiedName, childPort.kind, worldPose, worldFrame, childPort.metadata,
            childPort.resolution));
        }
      }

      for (promoted in finalAssembly.ports) {
        final targetPort = worldPorts.get(promoted.target);
        if (targetPort != null) {
          worldPorts.set(promoted.name,
            ResolvedPort(promoted.name, targetPort.kind, targetPort.pose, targetPort.frame, targetPort.metadata,
            targetPort.resolution));
        }
      }

      final compoundPart = Part(Shape.compound(transformedShapes));
      return Ok(CompiledBlueprintAssembly(finalAssembly, compoundPart, compiledChildren, worldPorts));
    } catch (error:Exception) {
      closeOwned();
      return Err('EvaluatedAssembly "${assembly.name}" compile failed: ${error.message}');
    }
  }

  static function compileInternal(blueprint:Blueprint, registry:Null<ComponentRegistry>,
      assetStore:Null<AssetStore>, maxDepth:Int,
      activeStack:Array<String>, inPassPrototypes:Map<String, CompiledBlueprint>,
      externalCache:Null<CompiledBlueprintCache>):Result<CompiledBlueprint, String> {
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
    var compiledPart:Null<Part> = null;
    var compiledDoc:Null<Document> = null;
    var mmPerUnit = 1.0;
    final featuresById = Map<String, Feature>();
    final exportedFeatureShapes = Map<String, Shape>();
    final finalFeatureIds = Map<String, Bool>();
    final compiledChildren = Map<String, CompiledBlueprint>();
    final resolvedPorts = Map<String, ResolvedPort>();
    final transformedShapes:Array<Shape> = [];
    final transformedByChild = Map<String, Shape>();

    function closeOwned():Void {
      final p = compiledPart;
      p?.close();
      final d = compiledDoc;
      if (d != null && !d.isClosed()) d.close();
      for (child in compiledChildren) child.close();
    }

    defer {
      for (shape in transformedShapes) shape.close();
      for (shape in exportedFeatureShapes) shape.close();
    }

    try {
      switch blueprint.body {
        case Part(partSource):
          final partOut = compilePart(blueprint, partSource, assetStore, hasElementNamePort(blueprint.ports))?;
          compiledPart = partOut.part;
          compiledDoc = partOut.document;
          mmPerUnit = partOut.mmPerUnit;
          for (id => feat in partOut.featuresById) featuresById.set(id, feat);
          for (id => shape in partOut.exportedFeatureShapes) exportedFeatureShapes.set(id, shape);
          for (id in partOut.finalFeatureIds.keys()) finalFeatureIds.set(id, true);

        case SubAssembly(childSpecs):
          if (registry == null) {
            return Err('Blueprint "${blueprint.componentId}" has a SubAssembly body; use compileWithRegistry(...) to compile sub-assemblies');
          }
          if (maxDepth <= 0) {
            return Err('Blueprint "${blueprint.componentId}" exceeded maximum SubAssembly recursion depth');
          }
          if (childSpecs.length == 0) {
            return Err('SubAssembly blueprint "${blueprint.componentId}" has no children');
          }

          final nextStack = activeStack.concat([componentKey]);
          for (child in childSpecs) {
            if (child.id.trim() == "") {
              closeOwned();
              return Err('SubAssembly "${blueprint.componentId}" contains a child with an empty id');
            }
            if (compiledChildren.exists(child.id)) {
              closeOwned();
              return Err('SubAssembly "${blueprint.componentId}" has duplicate child id "${child.id}"');
            }
            if (!child.pose.isValid()) {
              closeOwned();
              return Err('SubAssembly "${blueprint.componentId}" child "${child.id}" has an invalid pose');
            }
            var childFrame:AssemblyFrame;
            try {
              childFrame = poseToFrame(child.pose);
            } catch (error:Exception) {
              closeOwned();
              return Err('SubAssembly "${blueprint.componentId}" child "${child.id}" has an invalid pose: ${error.message}');
            }

            final descriptor = switch registry.resolve(child.componentId, child.version) {
              case Ok(d): d;
              case Err(e):
                closeOwned();
                return Err('SubAssembly "${blueprint.componentId}" child "${child.id}": $e');
            };
            final childBp = switch descriptor.build(child.inputs) {
              case Ok(bp): bp;
              case Err(e):
                closeOwned();
                return Err('SubAssembly "${blueprint.componentId}" child "${child.id}" build failed: $e');
            };
            final childHash = childBp.hash();
            final proto = inPassPrototypes.get(childHash);
            final cachedChild = (proto == null || proto.part.shape.isClosed()) && externalCache != null
              ? externalCache.get(childHash) : null;
            final childCompiled:CompiledBlueprint = if (proto != null && !proto.part.shape.isClosed()) {
              CompiledBlueprintCache.cloneCompiled(proto);
            } else if (cachedChild != null && !cachedChild.isClosed()) {
              final cloned = cachedChild.cloneCompiled();
              externalCache?.recordHits(1);
              inPassPrototypes.set(childHash, cloned);
              cloned;
            } else {
              final compiled = switch compileInternal(childBp, registry, assetStore, maxDepth - 1, nextStack,
                inPassPrototypes, externalCache) {
                  case Ok(c): c;
                  case Err(e):
                    closeOwned();
                    return Err(e);
                };
              inPassPrototypes.set(childHash, compiled);
              compiled;
            };
            compiledChildren.set(child.id, childCompiled);

            final placedShape = PlacementFrames.fromAssemblyFrame(childFrame).location.apply(childCompiled.part.shape);
            transformedShapes.push(placedShape);
            transformedByChild.set(child.id, placedShape);

            for (portName => childPort in childCompiled.ports) {
              final worldFrame = AssemblyFrames.compose(childFrame, childPort.frame);
              final worldPose = frameToPose(worldFrame);
              final qualifiedName = child.id + "." + portName;
              resolvedPorts.set(qualifiedName,
                ResolvedPort(qualifiedName, childPort.kind, worldPose, worldFrame, childPort.metadata,
                childPort.resolution));
            }
          }

          compiledPart = Part(Shape.compound(transformedShapes));
      }

      final part = compiledPart;
      if (part == null) {
        closeOwned();
        return Err('Blueprint "${blueprint.componentId}" produced no geometry');
      }

      for (bpPort in blueprint.ports) {
        final resolved = switch resolvePort(bpPort, part.shape, featuresById, exportedFeatureShapes, finalFeatureIds,
          transformedByChild, mmPerUnit) {
            case Ok(rp): rp;
            case Err(e):
              closeOwned();
              return Err('Blueprint "${blueprint.componentId}" port "${bpPort.name}": $e');
          };
        resolvedPorts.set(bpPort.name, resolved);
      }

      return Ok(CompiledBlueprint({
        componentId: blueprint.componentId,
        version: blueprint.version,
        blueprintHash: hash,
        part: part,
        document: compiledDoc,
        ports: resolvedPorts,
        facets: blueprint.facets,
        children: compiledChildren
      }));
    } catch (error:Exception) {
      closeOwned();
      return Err('Blueprint "${blueprint.componentId}" compile failed: ${error.message}');
    }
  }

  /**
   * Unified single-part OCCT compiler handling BOTH `PartBodySource.Features` and
   * `PartBodySource.HxonSource` through ONE lowered `FeatureGraphProgramData` batch execution
   * path, falling back to `DocumentHxon` only when an `HxonSource` requires sheet-metal
   * flat-pattern or curved constrained sketches.
   *
   * The two paths name holes, extrusions and sketch walls differently, so with `stableNames` (a port refers
   * to a name) an `HxonSource` compiles through `DocumentHxon` whatever its features are, and through the
   * batch only when `DocumentHxon` cannot evaluate it.
   */
  static function compilePart(blueprint:Blueprint, partSource:PartBodySource,
      assetStore:Null<AssetStore>, stableNames:Bool):Result<CompiledPartOutput, String> {
    var lowered:Null<LoweredFeatureGraph> = null;
    var preloadedImports:Null<PreloadedImportShapes> = null;
    var fallbackSource:Null<String> = null;

    defer {
      if (preloadedImports != null) {
        for (shape in preloadedImports.ownedShapes) shape.close();
      }
    }

    switch partSource {
      case Features(features):
        lowered = LoweredFeatureGraph(features, null, "bp-");

      case HxonSource(_documentId, source, params):
        final effectiveSource = switch PartComponent.applyParams(source, params) {
          case Ok(s): s;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
        };
        fallbackSource = effectiveSource;
        if (stableNames) {
          final named = DocumentHxon.parse(effectiveSource, null, null, null, null, assetStore);
          if (named is Ok(document)) return Ok(documentOutput(document));
          lowered = switch FeatureGraphLowerer.tryLowerSource(effectiveSource) {
            case Ok(l): l;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
          };
        } else {
          if (blueprint.assets.length > 0 || effectiveSource.contains("import")) {
            preloadedImports = switch preloadImportedShapes(effectiveSource, assetStore) {
              case Ok(p): p;
              case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
            };
          }
          lowered = switch FeatureGraphLowerer.tryLowerSourceWithSolvedSketchesExact(effectiveSource, null,
            preloadedImports?.boundsByKey) {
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

  /** Convert a kernel-free `BlueprintPose` into a CadKit/ProjectKit `AssemblyFrame`. */
  public static function poseToFrame(pose:BlueprintPose):AssemblyFrame {
    if (!pose.isValid()) throw ParametricError("Invalid BlueprintPose");
    final frame = AssemblyFrames.fromTransform(pose.toTransform3());
    AssemblyCodec.validateFrame(frame);
    return frame;
  }

  /** Convert an `AssemblyFrame` into a `BlueprintPose`. */
  public static function frameToPose(frame:AssemblyFrame):BlueprintPose {
    AssemblyCodec.validateFrame(frame);
    return BlueprintPose.fromTransform3(AssemblyFrames.toTransform(frame));
  }

  static function marshalFeatureGraphOps(program:FeatureGraphProgramData, useImportedShapes:Bool = false):{
    ops:Array<CadKit.FeatureOp>,
    profileXy:Array<Float>,
    profileLoops:Array<CadKit.FeatureProfileLoop>,
    pathXyz:Array<Float>,
    inputMeshXyz:Array<Float>,
    inputMeshIndices:Array<Int>,
    tags:Array<String>,
    idToOpIndex:Map<String, Int>,
    consumed:Map<Int, Bool>,
    outputOpIndex:Int
  } {
    final inputMeshXyz:Array<Float> = [];
    final inputMeshIndices:Array<Int> = [];
    final meshSlices:Array<{xyzOffset:Int, vertexCount:Int, indexOffset:Int, indexCount:Int}> = [];
    if (!useImportedShapes) {
      for (m in program.importedMeshes) {
        final xyzOffset = inputMeshXyz.length;
        final indexOffset = inputMeshIndices.length;
        final vertCount = Math.floor(m.xyz.length / 3);
        for (v in m.xyz) inputMeshXyz.push(v);
        for (idx in m.indices) inputMeshIndices.push(idx);
        meshSlices.push({
          xyzOffset: xyzOffset,
          vertexCount: vertCount,
          indexOffset: indexOffset,
          indexCount: m.indices.length
        });
      }
    }

    final ops:Array<CadKit.FeatureOp> = [];
    final tags:Array<String> = [];
    for (opData in program.ops) {
      final op = CadKit.FeatureOp();
      op.set_opcode(opData.opcode);
      op.set_flags(opData.flags);
      op.set_target(opData.target);
      op.set_tool(opData.tool);
      op.set_a(Geometry.vec3(opData.ax, opData.ay, opData.az));
      op.set_b(Geometry.vec3(opData.bx, opData.by, opData.bz));
      op.set_c(Geometry.vec3(opData.cx, opData.cy, opData.cz));
      if (opData.opcode == cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode.IMPORT_MESH) {
        if (useImportedShapes) {
          op.set_p0(opData.p0);
          op.set_p1(opData.p1);
          op.set_p2(0.0);
          op.set_p3(0.0);
          op.set_profileLoopOffset(0);
          op.set_profileLoopCount(0);
        } else {
          final meshIdx = Math.round(opData.p0);
          if (meshIdx >= 0 && meshIdx < meshSlices.length) {
            final slice = meshSlices[meshIdx];
            op.set_p0(slice.xyzOffset);
            op.set_p1(opData.p1);
            op.set_p2(slice.indexOffset);
            op.set_p3(0.0);
            op.set_profileLoopOffset(slice.vertexCount);
            op.set_profileLoopCount(slice.indexCount);
          } else {
            op.set_p0(opData.p0);
            op.set_p1(opData.p1);
            op.set_p2(opData.p2);
            op.set_p3(opData.p3);
            op.set_profileLoopOffset(opData.profileLoopOffset);
            op.set_profileLoopCount(opData.profileLoopCount);
          }
        }
      } else {
        op.set_p0(opData.p0);
        op.set_p1(opData.p1);
        op.set_p2(opData.p2);
        op.set_p3(opData.p3);
        op.set_profileLoopOffset(opData.profileLoopOffset);
        op.set_profileLoopCount(opData.profileLoopCount);
      }
      ops.push(op);
      tags.push(opData.tag);
    }
    final profileXy = [for (v in program.profileXy) v];
    final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
    for (k in 0...program.profileLoopCounts.length) {
      final loop = CadKit.FeatureProfileLoop();
      loop.set_vertexCount(program.profileLoopCounts[k]);
      loop.set_reserved(0);
      loop.set_stationZ(k < program.profileLoopZ.length ? program.profileLoopZ[k] : 0.0);
      profileLoops.push(loop);
    }
    final pathXyz = [for (v in program.pathXyz) v];
    return {
      ops: ops,
      profileXy: profileXy,
      profileLoops: profileLoops,
      pathXyz: pathXyz,
      inputMeshXyz: inputMeshXyz,
      inputMeshIndices: inputMeshIndices,
      tags: tags,
      idToOpIndex: program.idToOpIndex,
      consumed: program.consumed,
      outputOpIndex: program.outputOpIndex
    };
  }

  internal static function executeSingleProgramShape(program:FeatureGraphProgramData):Shape {
    final built = marshalFeatureGraphOps(program);
    final handle = if (built.profileLoops.length > 0 || built.pathXyz.length > 0) {
      CadKit.featureGraphExecuteWithProfilesChecked(built.ops, built.profileXy, built.profileLoops,
        built.pathXyz, "", built.outputOpIndex, 0);
    } else {
      CadKit.featureGraphExecuteChecked(built.ops, "", built.outputOpIndex, 0);
    };
    return Shape.fromOwnedHandle(handle);
  }

  static function buildFeatureGraphOps(componentId:String,
      features:ReadonlyArray<BlueprintFeature>,
      tagPrefix:String,
      explicitOutputId:Null<String>,
      circularSegments:Int = 0,
      ?importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>,
      useImportedShapes:Bool = false):Result<{
        ops:Array<CadKit.FeatureOp>,
        profileXy:Array<Float>,
        profileLoops:Array<CadKit.FeatureProfileLoop>,
        pathXyz:Array<Float>,
        inputMeshXyz:Array<Float>,
        inputMeshIndices:Array<Int>,
        tags:Array<String>,
        idToOpIndex:Map<String, Int>,
        consumed:Map<Int, Bool>,
        outputOpIndex:Int
      }, String> {
    final program = try FeatureGraphProgram.fromFeatures(features, circularSegments, tagPrefix, explicitOutputId,
      componentId, importedMeshes);
    return Ok(marshalFeatureGraphOps(program, useImportedShapes));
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

    final importShapeRefs:Array<CadKit.ShapeRef> = [];
    if (useImportedShapes && importedShapesByKey != null && importedMeshes != null) {
      for (m in importedMeshes) {
        final importedShape = importedShapesByKey.get(m.sha256);
        if (importedShape == null) {
          return Err('FeatureGraph "$componentId" missing imported OCCT shape for "${m.sha256}"');
        }
        final ref = CadKit.ShapeRef();
        ref.set_shape(importedShape.borrowHandle());
        importShapeRefs.push(ref);
      }
    }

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

      final batch = if (importShapeRefs.length > 0) {
        CadKit.featureGraphExecuteBatchWithInputsChecked(ops, built.profileXy, built.profileLoops,
          built.pathXyz, importShapeRefs, featureTags, outputOpIndex, 0, exportIndices);
      } else if (hasTables) {
        CadKit.featureGraphExecuteBatchWithProfilesChecked(ops, built.profileXy, built.profileLoops,
          built.pathXyz, featureTags, outputOpIndex, 0, exportIndices);
      } else {
        CadKit.featureGraphExecuteBatchChecked(ops, featureTags, outputOpIndex, 0, exportIndices);
      };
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

  static function resolvePort(bpPort:BlueprintPort, partShape:Shape, featuresById:Map<String, Feature>,
      exportedFeatureShapes:Map<String, Shape>, finalFeatureIds:Map<String, Bool>,
      childShapesById:Map<String, Shape>, mmPerUnit:Float):Result<ResolvedPort, String> {
    return switch bpPort.anchor {
      case DatumFrame(pose):
        if (!pose.isValid()) return Err("datum pose is invalid");
        final frame = poseToFrame(pose);
        Ok(ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata, null));

      case TopologyAnchor(target):
        final sourceShape = if (target.feature != "") {
          if (finalFeatureIds.exists(target.feature)) {
            partShape;
          } else {
            final exported = exportedFeatureShapes.get(target.feature);
            if (exported != null) {
              exported;
            } else {
              final feat = featuresById.get(target.feature);
              if (feat != null) {
                final s = feat.currentShape();
                if (s == null) return Err('feature "${target.feature}" produced no shape');
                s;
              } else {
                final childShape = childShapesById.get(target.feature);
                if (childShape == null) return Err('unknown feature or child "${target.feature}"');
                childShape;
              }
            }
          }
        } else {
          partShape;
        };
        final anchor = resolveTopologyAnchor(sourceShape, target);
        final rawFrame = anchor.frame;
        if (rawFrame == null) return Err(anchor.problem);
        final frame = mmPerUnit == 1.0
          ? rawFrame
          : AssemblyFrame(rawFrame.x * mmPerUnit, rawFrame.y * mmPerUnit, rawFrame.z * mmPerUnit,
          rawFrame.qx, rawFrame.qy, rawFrame.qz, rawFrame.qw);
        final pose = frameToPose(frame);
        if (!pose.isValid()) return Err("resolved topology frame is invalid");
        Ok(ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata, anchor.status));
    };
  }

  /**
    Resolve a `TopologySelector` against `shape`. Geometric, intent and index selectors select by geometry. Any other
    selector is a persistent element name, `name:` prefix optional, and follows TN-D9: the exact name, then an alias,
    then a structural relative, with the hints `captureTopologySelector` stored after the name separating what the name
    alone cannot. What stays tied is `Ambiguous`, never guessed.
   */
  public static function resolveTopologyAnchor(shape:Shape, target:TopologySelector):TopologyAnchorResolution {
    final selector = target.selector.trim();
    if (selector == "") return missingAnchor("empty topology selector");
    if (!isGeometricOrIndexSelector(selector)) return resolveNamedAnchor(shape, target.kind, selector);
    final selected = switch target.kind {
      case Face: selectFace(shape, selector);
      case Axis: selectAxis(shape, selector);
      case Edge: selectEdge(shape, selector);
      case Vertex, Point: selectVertex(shape, selector);
    };
    return switch selected {
      case Ok(subshape): anchorAt(subshape, ResolvedGeometric);
      case Err(problem): missingAnchor(problem);
    };
  }

  static function missingAnchor(problem:String):TopologyAnchorResolution
    return TopologyAnchorResolution(Missing, null, problem);

  /** The frame of `subshape`, which this closes. */
  static function anchorAt(subshape:Shape, status:TopologyAnchorStatus):TopologyAnchorResolution {
    defer subshape.close();
    return try {
      if (subshape.kind() == CadKit.ShapeKind.Vertex) {
        final p = subshape.center();
        TopologyAnchorResolution(status, AssemblyFrames.translation(p.get_x(), p.get_y(), p.get_z()), "");
      } else {
        TopologyAnchorResolution(status, GeometricConnectors.frameOf(subshape), "");
      }
    } catch (error:Exception) {
      missingAnchor(error.message);
    };
  }

  static function resolveNamedAnchor(shape:Shape, kind:TopologyKind, selector:String):TopologyAnchorResolution {
    final stored = switch parseNameSelector(selector, kind) {
      case Ok(s): s;
      case Err(problem): return missingAnchor(problem);
    };
    final hints = stored.hints;
    var element = hints?.kind ?? elementKind(kind);
    var found = hints != null ? TopologyResolver.resolve(shape, hints, element)
      : TopologyResolver.resolveNameOrRelative(shape, element, stored.name);
    // An axis may also be named by a circular edge.
    if (hints == null && kind == Axis && found.state == ReferenceState.Unresolved) {
      element = CadKit.ShapeKind.Edge;
      found = TopologyResolver.resolveNameOrRelative(shape, element, stored.name);
    }

    var index = found.index;
    var status:TopologyAnchorStatus = ResolvedGeometric;
    if (found.state == ReferenceState.Ambiguous) {
      final fitting = hints == null ? found.candidates
        : [for (candidate in found.candidates) if (fitsHints(shape, candidate, hints)) candidate];
      if (fitting.length != 1)
        return ambiguousAnchor(shape, element, stored.name, fitting.length == 0 ? found.candidates : fitting);
      index = fitting[0];
      status = ResolvedRelative;
    } else if (found.state != ReferenceState.Resolved) {
      return missingAnchor('no ${kindWord(element)} is named "${stored.name}"');
    } else if (found.method == ResolutionMethod.Relative) {
      status = ResolvedRelative;
    } else if (found.method == ResolutionMethod.Name) {
      status = shape.elementNames(element)[index] == stored.name ? ResolvedExact : ResolvedAlias;
    }

    final subshape = shape.subshape(element, index);
    if (kind == Axis && !hasAxis(subshape)) {
      subshape.close();
      return missingAnchor('"${stored.name}" names a ${kindWord(element)} without an axis');
    }
    return anchorAt(subshape, status);
  }

  static function ambiguousAnchor(shape:Shape, element:CadKit.ShapeKind, name:String,
      candidates:Array<Int>):TopologyAnchorResolution {
    final names = shape.elementNames(element);
    final labels = [for (index in candidates) ElementNames.label(names[index])];
    final choices:Array<String> = [];
    for (at in 0...candidates.length) {
      final subshape = shape.subshape(element, candidates[at]);
      defer subshape.close();
      choices.push('${labels[at]} (${TopologyFingerprint.capture(subshape).describe()})');
    }
    return TopologyAnchorResolution(Ambiguous(labels), null,
      '"${ElementNames.label(name)}" is ambiguous between ${choices.join("; ")}');
  }

  /** Whether the element is the same kind of surface or curve as the hints and, where it is flat or straight, points the same way. */
  static function fitsHints(shape:Shape, index:Int, hints:TopologyFingerprint):Bool {
    final subshape = shape.subshape(hints.kind, index);
    defer subshape.close();
    final candidate = TopologyFingerprint.capture(subshape);
    if (candidate.surfaceKind != hints.surfaceKind || candidate.curveKind != hints.curveKind) return false;
    final dot = candidate.dx * hints.dx + candidate.dy * hints.dy + candidate.dz * hints.dz;
    if (hints.surfaceKind == CadKit.SurfaceKind.Plane) return dot > 1.0 - 1e-6;
    if (hints.curveKind == CadKit.CurveKind.Line) return Math.abs(dot) > 1.0 - 1e-6;
    return true;
  }

  static function elementKind(kind:TopologyKind):CadKit.ShapeKind {
    return switch kind {
      case Face, Axis: CadKit.ShapeKind.Face;
      case Edge: CadKit.ShapeKind.Edge;
      case Vertex, Point: CadKit.ShapeKind.Vertex;
    };
  }

  static function kindWord(kind:CadKit.ShapeKind):String {
    if (kind == CadKit.ShapeKind.Face) return "face";
    return kind == CadKit.ShapeKind.Edge ? "edge" : "vertex";
  }

  static function hasAxis(subshape:Shape):Bool {
    if (subshape.kind() == CadKit.ShapeKind.Face) return isAxialSurface(subshape.surfaceKind());
    final curve = subshape.curveKind();
    return curve == CadKit.CurveKind.Circle || curve == CadKit.CurveKind.Ellipse;
  }

  /**
    The selector for element `index` of a compiled `shape` of `blueprint`: `name:` with its persistent name and
    geometric hints, or `index:` when it has no strong name of its own.

    An HXON part's first name port moves it to the compile path with stable names (`compilePart`), so the name is
    read from that path's shape. That path may order elements differently, so a part that already has ports selecting
    by index (`hasIndexPorts`) keeps its path and gets an index.
   */
  public static function captureTopologySelector(blueprint:Blueprint, shape:Shape, kind:TopologyKind, index:Int,
      hasIndexPorts:Bool, ?assetStore:AssetStore):String {
    final byIndex = 'index:$index';
    final element = elementKind(kind);
    if (index < 0 || index >= shape.subshapeCount(element)) return byIndex;
    final partSource = switch blueprint.body {
      case Part(source): source;
      case SubAssembly(_): return nameSelector(shape, kind, index) ?? byIndex;
    };
    if (partSource is Features(_)) return nameSelector(shape, kind, index) ?? byIndex;
    if (hasElementNamePort(blueprint.ports)) return hxonNameSelector(shape, kind, index) ?? byIndex;
    if (hasIndexPorts) return byIndex;

    final picked = shape.subshape(element, index);
    defer picked.close();
    final named = switch compilePart(blueprint, partSource, assetStore, true) {
      case Ok(output): output;
      case Err(_): return byIndex;
    };
    defer {
      for (exported in named.exportedFeatureShapes) exported.close();
      named.part.close();
      named.document?.close();
    }
    final geometry = TopologyFingerprint.withoutName(TopologyFingerprint.capture(picked));
    final same = TopologyResolver.resolve(named.part.shape, geometry, element);
    if (same.state != ReferenceState.Resolved) return byIndex;
    return hxonNameSelector(named.part.shape, kind, same.index) ?? byIndex;
  }

  /** `nameSelector`, or null for a name with a generated feature number in it, which the next inserted feature shifts. */
  static function hxonNameSelector(shape:Shape, kind:TopologyKind, index:Int):Null<String> {
    return try {
      DocumentHxon.requireStableName(shape.elementNames(elementKind(kind))[index]);
      nameSelector(shape, kind, index);
    } catch (_:ParametricError) {
      null;
    };
  }

  /** `name:<element name>;<hint>=<value>...`, or null unless the name is strong and the element's alone. */
  static function nameSelector(shape:Shape, kind:TopologyKind, index:Int):Null<String> {
    final element = elementKind(kind);
    final names = shape.elementNames(element);
    final name = names[index];
    if (name == "" || !ElementNames.isStrong(name) || [for (other in names) if (other == name) other].length != 1)
      return null;
    final subshape = shape.subshape(element, index);
    defer subshape.close();
    final record = DocumentCodec.encodeFingerprint(TopologyFingerprint.capture(subshape)).asObject();
    if (record == null) return null;
    final parts = ['name:$name'];
    for (field in record) {
      if (field.name == "name") continue;
      parts.push('${field.name}=${field.value.asText() ?? Json.print(field.value)}');
    }
    return parts.join(";");
  }

  /** Reads `nameSelector` text, or a bare name. The hints drop a name made by other naming rules (TN-D13). */
  static function parseNameSelector(selector:String, kind:TopologyKind):Result<{
    name:String,
    hints:Null<TopologyFingerprint>
  }, String> {
    final parts = (stripPrefix(selector, "name:") ?? selector).split(";");
    final name = parts[0].trim();
    if (name == "") return Err('topology selector "$selector" has no element name');
    if (parts.length == 1) return Ok({name: name, hints: null});
    final fields = [JsonField("name", Text(name))];
    var element = elementKind(kind);
    for (part in parts.slice(1)) {
      final equals = part.indexOf("=");
      if (equals <= 0) return Err('topology selector hint "$part" is not "name=value"');
      final key = part.substring(0, equals).trim();
      final text = part.substring(equals + 1).trim();
      final value:JsonValue = switch Float.parse(text) {
        case Ok(number): Number(number);
        case Err(_): Text(text);
      };
      // Only an edge's hints say where along it the position was taken.
      if (key == "anchor") element = CadKit.ShapeKind.Edge;
      fields.push(JsonField(key, value));
    }
    return try {
      Ok({name: name, hints: DocumentCodec.decodeFingerprint(JsonValue.Object(JsonObject.of(fields)), element)});
    } catch (error:ParametricError) {
      Err('topology selector "$selector": ${error.message}');
    };
  }

  static function selectFace(shape:Shape, selector:String):Result<Shape, String> {
    final indexSpec = stripPrefix(selector, "index:");
    if (indexSpec != null) {
      final idx = try parseIndex(indexSpec, shape.subshapeCount(CadKit.ShapeKind.Face), "face");
      return Ok(shape.subshape(CadKit.ShapeKind.Face, idx));
    }

    final normalized = normalizeFaceAlias(selector);
    if (normalized.startsWith("cylinder")) {
      return selectAxialFace(shape, normalized);
    }

    final dirSpec = parseDirectionSelector(stripPrefix(normalized, "plane:") ?? normalized);
    if (dirSpec != null) {
      return selectPlanarFaceByDirection(shape, dirSpec.mode, dirSpec.dir, selector, dirSpec.requireSigned);
    }

    return Err('selector "$selector" does not select a face');
  }

  static function selectAxis(shape:Shape, selector:String):Result<Shape, String> {
    final indexSpec = stripPrefix(selector, "index:");
    if (indexSpec != null) {
      final idx = try parseIndex(indexSpec, shape.subshapeCount(CadKit.ShapeKind.Face), "face");
      final face = shape.subshape(CadKit.ShapeKind.Face, idx);
      if (!isAxialSurface(face.surfaceKind())) {
        face.close();
        return Err('face index $idx is not an axial surface');
      }
      return Ok(face);
    }

    final lower = selector.toLowerCase();
    if (lower == "cylinder" || lower.startsWith("cylinder:")) {
      return selectAxialFace(shape, lower);
    }
    final circleSpec = stripPrefix(lower, "circle:");
    if (lower == "circle" || circleSpec != null) {
      return selectCurveEdge(shape, CadKit.CurveKind.Circle, circleSpec ?? "", selector);
    }

    return Err('selector "$selector" does not select an axis');
  }

  static function selectEdge(shape:Shape, selector:String):Result<Shape, String> {
    final indexSpec = stripPrefix(selector, "index:");
    if (indexSpec != null) {
      final idx = try parseIndex(indexSpec, shape.subshapeCount(CadKit.ShapeKind.Edge), "edge");
      return Ok(shape.subshape(CadKit.ShapeKind.Edge, idx));
    }

    final lower = selector.toLowerCase();
    final circleSpec = stripPrefix(lower, "circle:");
    if (lower == "circle" || circleSpec != null) {
      return selectCurveEdge(shape, CadKit.CurveKind.Circle, circleSpec ?? "", selector);
    }
    final lineSpec = stripPrefix(lower, "line:");
    if (lower == "line" || lineSpec != null) {
      return selectCurveEdge(shape, CadKit.CurveKind.Line, lineSpec ?? "", selector);
    }

    return Err('selector "$selector" does not select an edge');
  }

  static function selectVertex(shape:Shape, selector:String):Result<Shape, String> {
    final indexSpec = stripPrefix(selector, "index:");
    if (indexSpec != null) {
      final idx = try parseIndex(indexSpec, shape.subshapeCount(CadKit.ShapeKind.Vertex), "vertex");
      return Ok(shape.subshape(CadKit.ShapeKind.Vertex, idx));
    }

    return Err('selector "$selector" does not select a vertex');
  }

  static function selectPlanarFaceByDirection(shape:Shape, mode:String, dir:Vector,
      rawSelector:String, requireSigned:Bool = false):Result<Shape, String> {
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    final candidates:Array<{index:Int, score:Float, signedMatch:Bool}> = [];
    for (i in 0...count) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      final dot = normal.dot(dir);
      if (Math.abs(dot) < 1.0 - 1e-5) continue;
      final center = Vector.fromNative(face.center());
      candidates.push({index: i, score: center.dot(dir), signedMatch: dot > 0});
    }
    if (candidates.length == 0) return Err('face selector "$rawSelector" matched no planar face');

    // Prefer faces whose outward normal aligns with `dir` for "max" (or always when `requireSigned` is set).
    final aligned = [for (c in candidates) if (c.signedMatch) c];
    final pool = if (requireSigned) {
      aligned;
    } else if (mode == "max" && aligned.length > 0) {
      aligned;
    } else {
      candidates;
    };
    if (pool.length == 0) return Err('face selector "$rawSelector" matched no planar face');

    var bestScore = pool[0].score;
    for (c in pool) {
      if (mode == "min" ? c.score < bestScore : c.score > bestScore) bestScore = c.score;
    }
    final winners = [for (c in pool) if (Math.abs(c.score - bestScore) <= 1e-4) c.index];
    if (winners.length != 1)
      return Err('face selector "$rawSelector" matched ${winners.length} faces (expected 1)');
    return Ok(shape.subshape(CadKit.ShapeKind.Face, winners[0]));
  }

  static function selectAxialFace(shape:Shape, spec:String):Result<Shape, String> {
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    final candidates:Array<{index:Int, radius:Float, dir:Vector}> = [];
    for (i in 0...count) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (!isAxialSurface(face.surfaceKind())) continue;
      final ax = face.faceAxis();
      final dir = Vector.fromNative(ax.get_direction()).normalized();
      candidates.push({index: i, radius: ax.get_radius(), dir: dir});
    }
    if (candidates.length == 0) return Err('axial selector "$spec" matched no cylindrical/conical face');

    final qualifier = stripPrefix(spec, "cylinder:") ?? "";
    var pool = candidates;
    final axisSpec = stripPrefix(qualifier, "axis=");
    if (axisSpec != null) {
      final dir = parseSignedAxis(axisSpec);
      if (dir == null) return Err('invalid axis direction in "$spec"');
      pool = [for (c in candidates) if (Math.abs(c.dir.dot(dir)) > 1.0 - 1e-5) c];
      if (pool.length == 0) return Err('axial selector "$spec" matched no face with requested axis');
    }

    if (qualifier == "min_radius" || qualifier == "inner") {
      var minR = pool[0].radius;
      for (c in pool) {
        if (c.radius < minR) minR = c.radius;
      }
      final winners = [for (c in pool) if (Math.abs(c.radius - minR) <= 1e-4) c.index];
      if (winners.length != 1)
        return Err('axial selector "$spec" matched ${winners.length} faces with minimum radius');
      return Ok(shape.subshape(CadKit.ShapeKind.Face, winners[0]));
    }
    if (qualifier == "max_radius" || qualifier == "outer") {
      var maxR = pool[0].radius;
      for (c in pool) {
        if (c.radius > maxR) maxR = c.radius;
      }
      final winners = [for (c in pool) if (Math.abs(c.radius - maxR) <= 1e-4) c.index];
      if (winners.length != 1)
        return Err('axial selector "$spec" matched ${winners.length} faces with maximum radius');
      return Ok(shape.subshape(CadKit.ShapeKind.Face, winners[0]));
    }

    if (pool.length != 1)
      return Err('axial selector "$spec" is ambiguous (${pool.length} axial faces; use cylinder:min_radius, cylinder:max_radius, or element name)');
    return Ok(shape.subshape(CadKit.ShapeKind.Face, pool[0].index));
  }

  static function selectCurveEdge(shape:Shape, curveKind:CadKit.CurveKind, qualifier:String,
      rawSelector:String):Result<Shape, String> {
    final count = shape.subshapeCount(CadKit.ShapeKind.Edge);
    final candidates:Array<{index:Int, center:Vector}> = [];
    for (i in 0...count) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      if (edge.curveKind() != curveKind) continue;
      final pos = curveKind == CadKit.CurveKind.Circle ? Vector.fromNative(edge.edgeAxis().get_origin())
        : Vector.fromNative(edge.positionAt(0.5));
      candidates.push({index: i, center: pos});
    }
    if (candidates.length == 0) return Err('edge selector "$rawSelector" matched no edge');

    if (qualifier == "") {
      if (candidates.length != 1)
        return Err('edge selector "$rawSelector" matched ${candidates.length} edges (expected 1)');
      return Ok(shape.subshape(CadKit.ShapeKind.Edge, candidates[0].index));
    }

    final dirSpec = parseDirectionSelector(qualifier);
    if (dirSpec == null) return Err('unsupported edge selector qualifier "$qualifier"');
    var best = candidates[0].center.dot(dirSpec.dir);
    for (c in candidates) {
      final v = c.center.dot(dirSpec.dir);
      if (dirSpec.mode == "min" ? v < best : v > best) best = v;
    }
    final winners = [for (c in candidates) if (Math.abs(c.center.dot(dirSpec.dir) - best) <= 1e-4) c.index];
    if (winners.length != 1)
      return Err('edge selector "$rawSelector" matched ${winners.length} edges (expected 1)');
    return Ok(shape.subshape(CadKit.ShapeKind.Edge, winners[0]));
  }

  static function isAxialSurface(surface:CadKit.SurfaceKind):Bool
    return surface == CadKit.SurfaceKind.Cylinder || surface == CadKit.SurfaceKind.Cone
      || surface == CadKit.SurfaceKind.Torus;

  static function normalizeFaceAlias(selector:String):String {
    return switch selector.toLowerCase() {
      case "top": "max:+z";
      case "bottom": "max:-z";
      case "front": "max:-y";
      case "back": "max:+y";
      case "right": "max:+x";
      case "left": "max:-x";
      default: selector.toLowerCase();
    };
  }

  static function parseDirectionSelector(spec:String):Null<{mode:String, dir:Vector, requireSigned:Bool}> {
    var requireSigned = false;
    var rest = spec;
    final alignedRest = stripPrefix(rest, "aligned:");
    if (alignedRest != null) {
      requireSigned = true;
      rest = alignedRest;
    }
    var mode = "max";
    var axisText = rest;
    final maxRest = stripPrefix(rest, "max:");
    final minRest = maxRest == null ? stripPrefix(rest, "min:") : null;
    if (maxRest != null) {
      mode = "max";
      axisText = maxRest;
    } else if (minRest != null) {
      mode = "min";
      axisText = minRest;
    }
    final dir = parseSignedAxis(axisText);
    return dir == null ? null : {mode: mode, dir: dir, requireSigned: requireSigned};
  }

  static function stripPrefix(text:String, prefix:String):Null<String> {
    final cursor = std.text.TextCursor(text);
    return cursor.skipText(prefix) ? text.slice(cursor.index()) : null;
  }

  static function parseSignedAxis(text:String):Null<Vector> {
    return switch text.trim().toLowerCase() {
      case "+x", "x": Vector.X();
      case "-x": Vector(-1, 0, 0);
      case "+y", "y": Vector.Y();
      case "-y": Vector(0, -1, 0);
      case "+z", "z": Vector.Z();
      case "-z": Vector(0, 0, -1);
      default: null;
    };
  }

  static function parseIndex(text:String, count:Int, label:String):Result<Int, String> {
    return switch Int.parse(text.trim()) {
      case Ok(parsed) if (parsed >= 0 && parsed < count): Ok(parsed);
      default: Err('invalid $label index "$text" (count=$count)');
    };
  }
}
