package materia.cad.parametric;

import materia.cad.ElementNames;
import materia.cad.Mesh;
import materia.cad.Shape;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.modeling.Part;
import materia.cad.threads.Threads;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.component.Blueprint.TopologySelector;
import materia.component.ComponentRegistry;
import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.PurePartComponent;
import std.collections.ReadonlyArray;
import std.expression.Value;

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

/**
 * Builds the solid of a feature kind that a `FeatureGraph` cannot encode, in millimetres in the blueprint's frame.
 * `inputs` is the feature's `inputs` record, empty when it has none. The compiler closes the returned part. Null means
 * that the provider does not know the kind either.
 */
typedef ExternalFeatureProvider = (feature:BlueprintFeature, inputs:Map<String, Value>) -> Null<Part>;

/** Optional asset store, recursion depth, cache and external solids for `BlueprintCompiler.compileAssembly`. */
typedef CompileAssemblyOptions = {
  ?assetStore:AssetStore,
  ?maxDepth:Int,
  ?cache:CompiledBlueprintCache,
  ?externalFeature:ExternalFeatureProvider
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
  /** The op that made each face of `mesh`, when a `ManifoldPreviewSession` made it. */
  public final faceOpMap:Array<Int> = [];
}

/**
 * Compiles pure-data ADR-006 `Blueprint`s (`Part` — `Features` or `HxonSource` — or recursive
 * `SubAssembly`) into CadKit B-rep solids (`Part`) and resolves all `BlueprintPort`s (`DatumFrame`
 * and `TopologyAnchor`) into concrete 3D frames.
 */
class BlueprintCompiler {
  /**
   * Compile a single-part `Blueprint` into a CadKit `Part` and concrete 3D port frames. One body of a multi-body
   * part is taken from the compiled whole, which `cache` keeps for its other bodies. `externalFeature` supplies the
   * solids of feature kinds that this compiler does not know.
   */
  public static function compile(blueprint:Blueprint, ?assetStore:AssetStore,
      ?cache:CompiledBlueprintCache,
      ?externalFeature:ExternalFeatureProvider):Result<CompiledBlueprint, String> {
    final pass = BlueprintCompilePass(null, assetStore, cache, externalFeature);
    defer pass.close();
    return compileInternal(blueprint, pass, 16, []);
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
    return BlueprintFastPreviewCompiler.compileFastPreviewInternal(blueprint, {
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
    return BlueprintFastPreviewCompiler.compileFastPreviewInternal(blueprint, {
      registry: registry,
      circularSegments: circularSegments,
      strictBrepOps: strictBrepOps,
      assetStore: assetStore,
      inPassCache: Map()
    }, maxDepth, []);
  }

  /**
   * Compile an already-lowered `LoweredFeatureGraph` (such as from a live-drag `.part.hxon`
   * candidate) directly into a watertight Manifold `FastPreviewMesh` in one native FFI call.
   */
  public static function compileLoweredFastPreviewMesh(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<FastPreviewMesh, String> {
    return BlueprintFastPreviewCompiler.executeManifoldFastPreview({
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
    return BlueprintFastPreviewCompiler.prepareLoweredFastPreview(componentId, lowered, circularSegments,
      strictBrepOps);
  }

  /** Compile any `Blueprint` (including recursive `SubAssembly` trees resolved via `registry`)
      into a CadKit `Part` and concrete 3D port frames. Identical child blueprint hashes within a
      `SubAssembly` compile once and clone via `Shape.cloneShape()`; when `cache` is provided,
      already-cached child solids are cloned directly with zero OCCT recompiles. `externalFeature` supplies the
      solids of feature kinds that this compiler does not know. */
  public static function compileWithRegistry(blueprint:Blueprint, registry:ComponentRegistry,
      ?assetStore:AssetStore, maxDepth:Int = 16,
      ?cache:CompiledBlueprintCache,
      ?externalFeature:ExternalFeatureProvider):Result<CompiledBlueprint, String> {
    final pass = BlueprintCompilePass(registry, assetStore, cache, externalFeature);
    defer pass.close();
    return compileInternal(blueprint, pass, maxDepth, []);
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
    return BlueprintAssemblyCompiler.compile(assembly, registry, options);
  }

  internal static function compileInternal(blueprint:Blueprint, pass:BlueprintCompilePass, maxDepth:Int,
      activeStack:Array<String>):Result<CompiledBlueprint, String> {
    final registry = pass.registry;
    final inPassPrototypes = pass.prototypes;
    final externalCache = pass.cache;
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

    final bodyName = blueprint.hxonSource()?.bodyName;
    if (bodyName != null) return compileBody(blueprint, bodyName, pass);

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
          final partOut = BlueprintPartBodyCompiler.compilePart(blueprint, partSource, pass)?;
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

            final descriptor = switch PurePartComponent.resolveReference(registry, child.componentId, child.version) {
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
              final compiled = switch compileInternal(childBp, pass, maxDepth - 1, nextStack) {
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
        final resolved = switch BlueprintAnchorResolver.resolvePort(bpPort, part.shape, featuresById,
          exportedFeatureShapes, finalFeatureIds,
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
   * One body of a multi-body part. The whole part is compiled once for all its bodies and kept in the cache, or for
   * this pass without one. A `CompiledBlueprint` of it has a child for each exported body.
   */
  static function compileBody(blueprint:Blueprint, bodyName:String,
      pass:BlueprintCompilePass):Result<CompiledBlueprint, String> {
    final owner = 'Blueprint "${blueprint.componentId}"';
    final source = blueprint.hxonSource();
    if (source == null) return Err('$owner has no body "$bodyName"');
    final whole = Blueprint(source.documentId, blueprint.version,
      Blueprint.hxonBody(source.documentId, source.source, source.params), [], [], [], blueprint.assets);
    final master = try pass.master(whole.hash() + "#bodies",
      () -> BlueprintPartBodyCompiler.compileMaster(whole, pass.assetStore))
      .mapErr(reason -> '$owner: $reason');
    final body = master.children.get(bodyName);
    if (body == null) {
      final names = [for (name in master.children.keys()) name].join(", ");
      return Err('$owner: the part exports no body "$bodyName" (bodies: $names)');
    }

    final ports = Map<String, ResolvedPort>();
    for (port in blueprint.ports) {
      final known = body.ports.get(port.name);
      if (known != null) {
        ports.set(port.name, known);
        continue;
      }
      switch BlueprintAnchorResolver.resolvePort(port, body.part.shape, Map(), Map(), Map(), Map(), 1.0) {
        case Ok(found): ports.set(port.name, found);
        case Err(reason):
          return Err('$owner port "${port.name}": $reason. If it is on another body, set `body` on the port');
      }
    }
    return Ok(CompiledBlueprint({
      componentId: blueprint.componentId,
      version: blueprint.version,
      blueprintHash: blueprint.hash(),
      part: Part(body.part.shape.cloneShape()),
      document: null,
      ports: ports,
      facets: blueprint.facets
    }));
  }

  /**
   * Add to `ports`, by occurrence id, the frames of the face ports (`face:...`) that the mates of `assembly` name, read
   * from the solids `shapeOf` gives. `Err` names the first face that cannot be found; the other frames are still added.
   */
  public static function addMateFacePorts(assembly:EvaluatedAssembly, ports:Map<String, Map<String, BlueprintPose>>,
      shapeOf:(String) -> Null<Shape>):Result<Void, String> {
    var problem:Null<String> = null;
    for (mate in assembly.mates) {
      for (end in [mate.from, mate.to]) {
        final split = end.splitOnce(".");
        if (split == null) continue;
        final occId = split.before.trim();
        final portName = split.after.trim();
        if (!isFacePort(portName)) continue;
        final shape = shapeOf(occId);
        if (shape == null) continue;
        switch resolveFacePort(shape, portName) {
          case Ok(pose):
            var named = ports.get(occId);
            if (named == null) {
              named = Map<String, BlueprintPose>();
              ports.set(occId, named);
            }
            named.set(portName, pose);
          case Err(reason):
            if (problem == null) problem = 'Occurrence #$occId: $reason';
        }
      }
    }
    final failed = problem;
    return failed == null ? Ok() : Err(failed);
  }

  /** Whether `portName` names a face of a solid rather than a port its blueprint declares. */
  public static function isFacePort(portName:String):Bool
    return portName.startsWith("face:") || portName.startsWith("face-min:") || portName.startsWith("face-max:");

  /** The frame of a face port on `shape`, in the shape's own coordinates. */
  public static function resolveFacePort(shape:Shape, portName:String):Result<BlueprintPose, String>
    return BlueprintAnchorResolver.resolveFacePort(shape, portName);

  /**
   * The persistent name of face `index` when a face port can rely on it after an edit: strong, the face's alone, and free
   * of generated feature numbers. Null otherwise, as for imported solids without names.
   */
  public static function stableFaceName(shape:Shape, index:Int):Null<String> {
    final name = shape.elementNames(CadKit.ShapeKind.Face)[index];
    if (name == "" || !ElementNames.isStrong(name) || Threads.namedIndices(shape, name).length != 1) return null;
    return try {
      DocumentHxon.requireStableName(name);
      name;
    } catch (_:ParametricError) {
      null;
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

  /**
    Resolve a `TopologySelector` against `shape`. Geometric, intent and index selectors select by geometry. Any other
    selector is a persistent element name, `name:` prefix optional, and follows TN-D9: the exact name, then an alias,
    then a structural relative, with the hints `captureTopologySelector` stored after the name separating what the name
    alone cannot. What stays tied is `Ambiguous`, never guessed.
   */
  public static function resolveTopologyAnchor(shape:Shape, target:TopologySelector):TopologyAnchorResolution {
    return BlueprintAnchorResolver.resolveTopologyAnchor(shape, target);
  }

  /**
    The selector for element `index` of a compiled `shape` of `blueprint`: `name:` with its persistent name and
    geometric hints, or `index:` when it has no strong name of its own.

    Because part compilation executes lowerable `.part.hxon` documents through ONE checkpointed `FeatureGraph` engine,
    every element already carries its persistent name on `shape` with zero recompilation.
   */
  public static function captureTopologySelector(blueprint:Blueprint, shape:Shape, kind:TopologyKind, index:Int,
      hasIndexPorts:Bool, ?_assetStore:AssetStore):String {
    return BlueprintAnchorResolver.captureTopologySelector(blueprint, shape, kind, index, hasIndexPorts, _assetStore);
  }
}
