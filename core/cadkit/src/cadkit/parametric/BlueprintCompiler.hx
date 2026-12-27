package cadkit.parametric;

import cadkit.ElementNames;
import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintBody;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.Blueprint.PortAnchor;
import componentkit.Blueprint.TopologyKind;
import componentkit.Blueprint.TopologySelector;
import componentkit.ComponentRegistry;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.LengthUnit;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Concrete 3D frame of a resolved `BlueprintPort` (in millimetres). */
struct ResolvedPort {
  public final name:String;
  public final kind:String;
  public final pose:BlueprintPose;
  public final frame:AssemblyFrame;
  public final metadata:Map<String, Value>;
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

  public function new(componentId:String, version:String, blueprintHash:String, part:Part,
      document:Null<Document>, ports:Map<String, ResolvedPort>, facets:ReadonlyArray<BlueprintFacet>,
      ?children:Map<String, CompiledBlueprint>) {
    this.componentId = componentId;
    this.version = version;
    this.blueprintHash = blueprintHash;
    this.part = part;
    this.document = document;
    this.ports = ports;
    this.facets = facets;
    this.children = children ?? new Map();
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

/**
 * Compiles pure-data ADR-006 `Blueprint`s (`HxonPart`, `FeatureGraph`, `PinnedAsset`, or
 * recursive `SubAssembly`) into CadKit B-rep solids (`Part`) and resolves all `BlueprintPort`s
 * (`DatumFrame` and `TopologyAnchor`) into concrete 3D frames.
 */
class BlueprintCompiler {
  static inline final FLAG_STRICT_BREP_OPS = 2;

  /** Compile a single-part `Blueprint` into a CadKit `Part` and concrete 3D port frames. */
  public static function compile(blueprint:Blueprint,
      ?assetResolver:(String) -> Result<String, String>):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, null, assetResolver, 16, [], new Map(), null);
  }

  /**
   * Compile a `FeatureGraph` or lowerable `HxonPart` `Blueprint` directly into a watertight
   * preview `Mesh` via the Manifold native backend in a single FFI call (zero OCCT shape
   * allocations).
   *
   * `circularSegments`: segment count for cylinders, holes, and spheres (`0` uses default 64).
   * `strictBrepOps`: when `true`, fails on B-Rep-only ops (`fillet`/`chamfer`); when `false`
   * (default), skips them in fast-preview mode and reports the count in `skippedBrepOps`.
   */
  public static function compileFastPreviewMesh(blueprint:Blueprint, circularSegments:Int = 0,
      strictBrepOps:Bool = false):Result<FastPreviewMesh, String> {
    return compileFastPreviewInternal(blueprint, null, circularSegments, strictBrepOps, 16, [], new Map());
  }

  /**
   * Compile any `FeatureGraph`, lowerable `HxonPart`, or recursive `SubAssembly` `Blueprint`
   * (resolved via `registry`) directly into a combined Manifold `FastPreviewMesh` with zero OCCT
   * shape allocations. Identical child blueprint hashes within the same sub-assembly are compiled
   * once and instanced at each child's rigid `BlueprintPose`.
   */
  public static function compileFastPreviewMeshWithRegistry(blueprint:Blueprint, registry:ComponentRegistry,
      circularSegments:Int = 0, strictBrepOps:Bool = false, maxDepth:Int = 16):Result<FastPreviewMesh, String> {
    return compileFastPreviewInternal(blueprint, registry, circularSegments, strictBrepOps, maxDepth, [], new Map());
  }

  static function compileFastPreviewInternal(blueprint:Blueprint, registry:Null<ComponentRegistry>,
      circularSegments:Int, strictBrepOps:Bool, maxDepth:Int, activeStack:Array<String>,
      inPassCache:Map<String, FastPreviewMesh>):Result<FastPreviewMesh, String> {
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

    var features:ReadonlyArray<BlueprintFeature>;
    var tagPrefix = "bp-";
    var explicitOutputId:Null<String> = null;

    switch blueprint.body {
      case FeatureGraph(fg):
        features = fg;
      case HxonPart(_documentId, source, params):
        final effectiveSource = switch PartComponent.applyParams(source, params) {
          case Ok(s): s;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
        };
        final lowered = switch FeatureGraphLowerer.tryLowerSourceWithSolvedSketches(effectiveSource) {
          case Ok(l): l;
          case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
        };
        if (lowered == null) {
          return Err('Blueprint "${blueprint.componentId}" HxonPart uses B-Rep operations outside the fast-preview FeatureGraph subset');
        }
        features = lowered.features;
        tagPrefix = lowered.tagPrefix;
        explicitOutputId = lowered.outputFeatureId;
      case PinnedAsset(_, _, _):
        return Err('Blueprint "${blueprint.componentId}" PinnedAsset requires OCCT compile(...)');
      case SubAssembly(childSpecs):
        if (registry == null) {
          return Err('Blueprint "${blueprint.componentId}" SubAssembly requires compileFastPreviewMeshWithRegistry(...)');
        }
        if (childSpecs.length == 0) {
          return Err('SubAssembly blueprint "${blueprint.componentId}" has no children');
        }
        final nextStack = activeStack.concat([componentKey]);
        final seenChildIds = new Map<String, Bool>();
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
          final childPreview = compileFastPreviewInternal(childBp, registry, circularSegments, strictBrepOps,
            maxDepth - 1, nextStack, inPassCache)?;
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
        final combined = new FastPreviewMesh(blueprint.componentId, blueprint.version, hash, merged.mesh,
          merged.bounds, totalVolume, totalTriangles, totalSkipped, allWatertight);
        inPassCache.set(hash, combined);
        return Ok(combined);
    }

    final result = try executeManifoldFastPreview(blueprint.componentId, blueprint.version, hash, features, tagPrefix,
      explicitOutputId, circularSegments, strictBrepOps);
    inPassCache.set(hash, result);
    return Ok(result);
  }

  /**
   * Compile an already-lowered `LoweredFeatureGraph` (such as from a live-drag `.part.hxon`
   * candidate) directly into a watertight Manifold `FastPreviewMesh` in one native FFI call.
   */
  public static function compileLoweredFastPreviewMesh(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<FastPreviewMesh, String> {
    return executeManifoldFastPreview(componentId, "preview", componentId, lowered.features, lowered.tagPrefix,
      lowered.outputFeatureId, circularSegments, strictBrepOps);
  }

  /**
   * Build a reusable `PreparedManifoldGraph` command buffer from a lowered `.part.hxon` graph so
   * interactive drags can mutate scalar op slots in-place without re-parsing or re-lowering HXON.
   */
  public static function prepareLoweredFastPreview(componentId:String, lowered:LoweredFeatureGraph,
      circularSegments:Int = 0, strictBrepOps:Bool = false):Result<PreparedManifoldGraph, String> {
    final built = try buildFeatureGraphOps(componentId, lowered.features, lowered.tagPrefix, lowered.outputFeatureId,
      circularSegments);
    final flags = strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
    return Ok(new PreparedManifoldGraph(componentId, "preview", componentId, built.ops, built.idToOpIndex,
      built.profileXy, built.profileLoops, built.pathXyz, [], [], built.outputOpIndex, flags));
  }

  static function executeManifoldFastPreview(componentId:String, version:String, hash:String,
      features:ReadonlyArray<BlueprintFeature>, tagPrefix:String, explicitOutputId:Null<String>,
      circularSegments:Int, strictBrepOps:Bool):Result<FastPreviewMesh, String> {
    final built = try buildFeatureGraphOps(componentId, features, tagPrefix, explicitOutputId,
      circularSegments);
    final flags = strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
    try {
      if (built.profileLoops.length == 0 && built.pathXyz.length == 0) {
        final out = CadKit.featureGraphExecuteManifoldMeshChecked(built.ops, built.outputOpIndex, flags,
          circularSegments);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok(new FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
          summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
          summary.get_watertight() != 0));
      }
      final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(built.ops, built.profileXy,
        built.profileLoops, built.pathXyz, built.outputOpIndex, flags, circularSegments);
      defer out.out_mesh.close();
      final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
      final summary = out.out_summary;
      return Ok(new FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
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
      ?assetResolver:(String) -> Result<String, String>, maxDepth:Int = 16,
      ?cache:CompiledBlueprintCache):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, registry, assetResolver, maxDepth, [], new Map(), cache);
  }

  static function compileInternal(blueprint:Blueprint, registry:Null<ComponentRegistry>,
      assetResolver:Null<(String) -> Result<String, String>>, maxDepth:Int,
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
    final featuresById = new Map<String, Feature>();
    final exportedFeatureShapes = new Map<String, Shape>();
    final finalFeatureIds = new Map<String, Bool>();
    final compiledChildren = new Map<String, CompiledBlueprint>();
    final resolvedPorts = new Map<String, ResolvedPort>();
    final transformedShapes:Array<Shape> = [];
    final transformedByChild = new Map<String, Shape>();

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
        case HxonPart(_documentId, source, params):
          final effectiveSource = switch PartComponent.applyParams(source, params) {
            case Ok(s): s;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
          };
          final lowered = switch FeatureGraphLowerer.tryLowerSource(effectiveSource) {
            case Ok(l): l;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
          };
          if (lowered != null) {
            final batchOut = compileFeatureGraphBatch(blueprint.componentId, lowered.features, blueprint.ports,
              lowered.tagPrefix, lowered.outputFeatureId)?;
            compiledPart = batchOut.part;
            for (id => shape in batchOut.exportedById) exportedFeatureShapes.set(id, shape);
            for (id in batchOut.finalFeatureIds.keys()) finalFeatureIds.set(id, true);
          } else {
            final docHxon = switch DocumentHxon.parse(effectiveSource) {
              case Ok(d): d;
              case Err(e): return Err('Blueprint "${blueprint.componentId}" HxonPart compile failed: $e');
            };
            compiledDoc = docHxon.document;
            mmPerUnit = LengthUnit.metresPerUnit(docHxon.part.length_unit) * 1000.0;
            for (step in docHxon.timeline()) {
              final feat = docHxon.featureByBlockId(step.id);
              if (feat != null) featuresById.set(step.id, feat);
            }
            compiledPart = new Part(docHxon.result().cloneShape());
          }

        case FeatureGraph(features):
          final batchOut = compileFeatureGraphBatch(blueprint.componentId, features, blueprint.ports, "bp-", null)?;
          compiledPart = batchOut.part;
          for (id => shape in batchOut.exportedById) exportedFeatureShapes.set(id, shape);
          for (id in batchOut.finalFeatureIds.keys()) finalFeatureIds.set(id, true);

        case PinnedAsset(path, sha256, format):
          compiledPart = compilePinnedAsset(path, sha256, format, assetResolver)?;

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
              final compiled = switch compileInternal(childBp, registry, assetResolver, maxDepth - 1, nextStack,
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
                new ResolvedPort(qualifiedName, childPort.kind, worldPose, worldFrame, childPort.metadata));
            }
          }

          compiledPart = new Part(Shape.compound(transformedShapes));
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

      return Ok(new CompiledBlueprint(blueprint.componentId, blueprint.version, hash, part, compiledDoc,
        resolvedPorts, blueprint.facets, compiledChildren));
    } catch (error:Exception) {
      closeOwned();
      return Err('Blueprint "${blueprint.componentId}" compile failed: ${error.message}');
    }
  }

  /** Convert a kernel-free `BlueprintPose` into a CadKit/ProjectKit `AssemblyFrame`. */
  public static function poseToFrame(pose:BlueprintPose):AssemblyFrame {
    if (!pose.isValid()) throw new ParametricError("Invalid BlueprintPose");
    return AssemblyFrames.fromRotationMatrix(pose.ox, pose.oy, pose.oz,
      [pose.xx, pose.yx, pose.zx, pose.xy, pose.yy, pose.zy, pose.xz, pose.yz, pose.zz]);
  }

  /** Convert an `AssemblyFrame` into a `BlueprintPose`. */
  public static function frameToPose(frame:AssemblyFrame):BlueprintPose {
    final m = AssemblyFrames.toRotationMatrix(frame);
    return new BlueprintPose(frame.x, frame.y, frame.z, m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]);
  }

  static function compilePinnedAsset(assetPath:String, sha256:String, format:String,
      assetResolver:Null<(String) -> Result<String, String>>):Result<Part, String> {
    final fmt = format.trim().toLowerCase();
    if (fmt != "step" && fmt != "stp") return Err('Unsupported pinned asset format "$format"');
    final expectedSha = sha256.trim().toLowerCase();
    if (!isHexSha256(expectedSha)) return Err('Invalid SHA-256 digest "$sha256"');

    var resolvedPath:String;
    if (assetResolver != null) {
      resolvedPath = switch assetResolver(assetPath) {
        case Ok(p): p;
        case Err(e): return Err('Failed to resolve pinned asset "$assetPath": $e');
      };
    } else if (std.fs.Files.metadata(assetPath).isOk()) {
      resolvedPath = assetPath;
    } else {
      try {
        resolvedPath = PinnedAssets.path(assetPath, expectedSha);
      } catch (e:Exception) {
        return Err('Cannot locate pinned asset "$assetPath": ${e.message}');
      }
    }

    final bytes = switch std.fs.Files.read(resolvedPath) {
      case Ok(b): b;
      case Err(e): return Err('Pinned asset "$assetPath" could not be read at "$resolvedPath": $e');
    };
    final actualSha = std.crypto.Sha256.digest(bytes).toHex().toLowerCase();
    if (actualSha != expectedSha)
      return Err('Pinned asset "$assetPath" SHA-256 mismatch: expected $expectedSha, got $actualSha');

    final shape = switch Shape.tryImportStep(resolvedPath) {
      case Ok(s): s;
      case Err(e): return Err('Failed to import STEP asset "$resolvedPath": ${e.message}');
    };
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0) {
      shape.close();
      return Err('Pinned asset "$assetPath" ($expectedSha) contains no valid solid');
    }
    return Ok(new Part(shape));
  }

  static function marshalFeatureGraphOps(program:FeatureGraphProgramData):{
    ops:Array<CadKit.FeatureOp>,
    profileXy:Array<Float>,
    profileLoops:Array<CadKit.FeatureProfileLoop>,
    pathXyz:Array<Float>,
    tags:Array<String>,
    idToOpIndex:Map<String, Int>,
    consumed:Map<Int, Bool>,
    outputOpIndex:Int
  } {
    final ops:Array<CadKit.FeatureOp> = [];
    final tags:Array<String> = [];
    for (opData in program.ops) {
      final op = new CadKit.FeatureOp();
      op.set_opcode(opData.opcode);
      op.set_flags(opData.flags);
      op.set_target(opData.target);
      op.set_tool(opData.tool);
      op.set_a(Geometry.vec3(opData.ax, opData.ay, opData.az));
      op.set_b(Geometry.vec3(opData.bx, opData.by, opData.bz));
      op.set_c(Geometry.vec3(opData.cx, opData.cy, opData.cz));
      op.set_p0(opData.p0);
      op.set_p1(opData.p1);
      op.set_p2(opData.p2);
      op.set_p3(opData.p3);
      op.set_profileLoopOffset(opData.profileLoopOffset);
      op.set_profileLoopCount(opData.profileLoopCount);
      ops.push(op);
      tags.push(opData.tag);
    }
    final profileXy = [for (v in program.profileXy) v];
    final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
    for (k in 0...program.profileLoopCounts.length) {
      final loop = new CadKit.FeatureProfileLoop();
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
      tags: tags,
      idToOpIndex: program.idToOpIndex,
      consumed: program.consumed,
      outputOpIndex: program.outputOpIndex
    };
  }

  @:allow(cadkit.parametric.features.HelixFeature)
  @:allow(cadkit.parametric.features.RibFeature)
  static function executeSingleProgramShape(program:FeatureGraphProgramData):Shape {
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
      circularSegments:Int = 0):Result<{
        ops:Array<CadKit.FeatureOp>,
        profileXy:Array<Float>,
        profileLoops:Array<CadKit.FeatureProfileLoop>,
        pathXyz:Array<Float>,
        tags:Array<String>,
        idToOpIndex:Map<String, Int>,
        consumed:Map<Int, Bool>,
        outputOpIndex:Int
      }, String> {
    final program = try FeatureGraphProgram.fromFeatures(features, circularSegments, tagPrefix, explicitOutputId,
      componentId);
    return Ok(marshalFeatureGraphOps(program));
  }

  static function compileFeatureGraphBatch(componentId:String,
      features:ReadonlyArray<BlueprintFeature>,
      ports:ReadonlyArray<BlueprintPort>,
      tagPrefix:String,
      explicitOutputId:Null<String>):Result<{
        part:Part,
        exportedById:Map<String, Shape>,
        finalFeatureIds:Map<String, Bool>
      }, String> {
    final built = try buildFeatureGraphOps(componentId, features, tagPrefix, explicitOutputId);
    final ops = built.ops;
    final tags = built.tags;
    final idToOpIndex = built.idToOpIndex;
    final consumed = built.consumed;
    final outputOpIndex = built.outputOpIndex;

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
    final seenExports = new Map<String, Bool>();
    final finalFeatureIds = new Map<String, Bool>();
    for (bpPort in ports) {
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
        final handle = if (hasTables) {
          CadKit.featureGraphExecuteWithProfilesChecked(ops, built.profileXy, built.profileLoops,
            built.pathXyz, featureTags, outputOpIndex, 0);
        } else {
          CadKit.featureGraphExecuteChecked(ops, featureTags, outputOpIndex, 0);
        };
        return Ok({
          part: new Part(Shape.fromOwnedHandle(handle)),
          exportedById: new Map(),
          finalFeatureIds: finalFeatureIds
        });
      }

      final batch = if (hasTables) {
        CadKit.featureGraphExecuteBatchWithProfilesChecked(ops, built.profileXy, built.profileLoops,
          built.pathXyz, featureTags, outputOpIndex, 0, exportIndices);
      } else {
        CadKit.featureGraphExecuteBatchChecked(ops, featureTags, outputOpIndex, 0, exportIndices);
      };
      defer batch.close();
      final resultShape = Shape.fromOwnedHandle(CadKit.featureBatchResultShapeChecked(batch.borrow()));
      final exportedById = new Map<String, Shape>();
      try {
        for (i in 0...exportIds.length) {
          final expHandle = CadKit.featureBatchExportShapeAtChecked(batch.borrow(), i);
          exportedById.set(exportIds[i], Shape.fromOwnedHandle(expHandle));
        }
        return Ok({
          part: new Part(resultShape),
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
        Ok(new ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata));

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
        final rawFrame = try resolveTopologyFrame(sourceShape, target);
        final frame = mmPerUnit == 1.0
          ? rawFrame
          : new AssemblyFrame(rawFrame.x * mmPerUnit, rawFrame.y * mmPerUnit, rawFrame.z * mmPerUnit,
          rawFrame.qx, rawFrame.qy, rawFrame.qz, rawFrame.qw);
        final pose = frameToPose(frame);
        if (!pose.isValid()) return Err("resolved topology frame is invalid");
        Ok(new ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata));
    };
  }

  /** Resolve a `TopologySelector` against `shape` into a concrete 3D `AssemblyFrame`. */
  public static function resolveTopologyFrame(shape:Shape, target:TopologySelector):Result<AssemblyFrame, String> {
    final selector = target.selector.trim();
    if (selector == "") return Err("empty topology selector");

    final subshape = switch target.kind {
      case Face: try selectFace(shape, selector);
      case Axis: try selectAxis(shape, selector);
      case Edge: try selectEdge(shape, selector);
      case Vertex, Point: try selectVertex(shape, selector);
    };
    defer subshape.close();

    return try {
      if (subshape.kind() == CadKit.ShapeKind.Vertex) {
        final p = subshape.center();
        Ok(AssemblyFrames.translation(p.get_x(), p.get_y(), p.get_z()));
      } else {
        Ok(GeometricConnectors.frameOf(subshape));
      }
    } catch (error:Exception) {
      Err(error.message);
    };
  }

  static function selectFace(shape:Shape, selector:String):Result<Shape, String> {
    if (ElementNames.isStrong(selector)) {
      final match = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, selector);
      if (match.state == ReferenceState.Resolved) return Ok(shape.subshape(CadKit.ShapeKind.Face, match.index));
      if (match.state == ReferenceState.Ambiguous) return Err('face selector "$selector" is ambiguous');
    }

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
      return selectPlanarFaceByDirection(shape, dirSpec.mode, dirSpec.dir, selector);
    }

    return selectByElementName(shape, CadKit.ShapeKind.Face, selector, false);
  }

  static function selectAxis(shape:Shape, selector:String):Result<Shape, String> {
    if (ElementNames.isStrong(selector)) {
      final faceMatch = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, selector);
      if (faceMatch.state == ReferenceState.Resolved) {
        final face = shape.subshape(CadKit.ShapeKind.Face, faceMatch.index);
        if (isAxialSurface(face.surfaceKind())) return Ok(face);
        face.close();
        return Err('axis selector "$selector" matched a non-axial face');
      }
      final edgeMatch = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Edge, selector);
      if (edgeMatch.state == ReferenceState.Resolved) {
        final edge = shape.subshape(CadKit.ShapeKind.Edge, edgeMatch.index);
        if (edge.curveKind() == CadKit.CurveKind.Circle || edge.curveKind() == CadKit.CurveKind.Ellipse)
          return Ok(edge);
        edge.close();
        return Err('axis selector "$selector" matched a non-circular edge');
      }
    }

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

    return selectByElementName(shape, CadKit.ShapeKind.Face, selector, true);
  }

  static function selectEdge(shape:Shape, selector:String):Result<Shape, String> {
    if (ElementNames.isStrong(selector)) {
      final match = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Edge, selector);
      if (match.state == ReferenceState.Resolved) return Ok(shape.subshape(CadKit.ShapeKind.Edge, match.index));
      if (match.state == ReferenceState.Ambiguous) return Err('edge selector "$selector" is ambiguous');
    }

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

    return selectByElementName(shape, CadKit.ShapeKind.Edge, selector, false);
  }

  static function selectVertex(shape:Shape, selector:String):Result<Shape, String> {
    if (ElementNames.isStrong(selector)) {
      final match = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Vertex, selector);
      if (match.state == ReferenceState.Resolved) return Ok(shape.subshape(CadKit.ShapeKind.Vertex, match.index));
      if (match.state == ReferenceState.Ambiguous) return Err('vertex selector "$selector" is ambiguous');
    }

    final indexSpec = stripPrefix(selector, "index:");
    if (indexSpec != null) {
      final idx = try parseIndex(indexSpec, shape.subshapeCount(CadKit.ShapeKind.Vertex), "vertex");
      return Ok(shape.subshape(CadKit.ShapeKind.Vertex, idx));
    }

    return selectByElementName(shape, CadKit.ShapeKind.Vertex, selector, false);
  }

  static function selectPlanarFaceByDirection(shape:Shape, mode:String, dir:Vector,
      rawSelector:String):Result<Shape, String> {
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

    // Prefer faces whose outward normal aligns with `dir` for "max", or opposite/parallel as appropriate.
    final aligned = [for (c in candidates) if (c.signedMatch) c];
    final pool = (mode == "max" && aligned.length > 0) ? aligned : candidates;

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

  static function selectByElementName(shape:Shape, kind:CadKit.ShapeKind, selector:String,
      axialOnly:Bool):Result<Shape, String> {
    final names = shape.elementNames(kind);
    final exact:Array<Int> = [];
    final partial:Array<Int> = [];
    for (i in 0...names.length) {
      final name = names[i];
      if (name != selector && !name.contains(selector)) continue;
      if (axialOnly) {
        final sub = shape.subshape(kind, i);
        final ok = isAxialSurface(sub.surfaceKind());
        sub.close();
        if (!ok) continue;
      }
      if (name == selector) exact.push(i) else partial.push(i);
    }
    if (exact.length == 1) return Ok(shape.subshape(kind, exact[0]));
    if (exact.length > 1) return Err('selector "$selector" matched ${exact.length} elements');
    if (partial.length == 1) return Ok(shape.subshape(kind, partial[0]));
    if (partial.length > 1) return Err('selector "$selector" is ambiguous (${partial.length} matches)');
    return Err('selector "$selector" did not match any topology element');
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

  static function parseDirectionSelector(spec:String):Null<{mode:String, dir:Vector}> {
    var mode = "max";
    var axisText = spec;
    final maxRest = stripPrefix(spec, "max:");
    final minRest = maxRest == null ? stripPrefix(spec, "min:") : null;
    if (maxRest != null) {
      mode = "max";
      axisText = maxRest;
    } else if (minRest != null) {
      mode = "min";
      axisText = minRest;
    }
    final dir = parseSignedAxis(axisText);
    return dir == null ? null : {mode: mode, dir: dir};
  }

  static function stripPrefix(text:String, prefix:String):Null<String> {
    final cursor = new std.text.TextCursor(text);
    return cursor.skipText(prefix) ? text.slice(cursor.index()) : null;
  }

  static function parseSignedAxis(text:String):Null<Vector> {
    return switch text.trim().toLowerCase() {
      case "+x", "x": Vector.X();
      case "-x": new Vector(-1, 0, 0);
      case "+y", "y": Vector.Y();
      case "-y": new Vector(0, -1, 0);
      case "+z", "z": Vector.Z();
      case "-z": new Vector(0, 0, -1);
      default: null;
    };
  }

  static function parseIndex(text:String, count:Int, label:String):Result<Int, String> {
    return switch Int.parse(text.trim()) {
      case Ok(parsed) if (parsed >= 0 && parsed < count): Ok(parsed);
      default: Err('invalid $label index "$text" (count=$count)');
    };
  }

  static function isHexSha256(text:String):Bool {
    final bytes = text.utf8Bytes();
    if (bytes.length != 64) return false;
    for (i in 0...64) {
      final c = bytes.get(i);
      if (!((c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "f".code))) return false;
    }
    return true;
  }
}
