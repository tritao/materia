package cadkit.parametric;

import cadkit.ElementNames;
import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.FeatureGraphLowerer.LoweredFeatureGraph;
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
    return p == null ? null : p.frame;
  }

  public function pose(name:String):Null<BlueprintPose> {
    final p = ports.get(name);
    return p == null ? null : p.pose;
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
  static inline final OP_BOX = 1;
  static inline final OP_CYLINDER = 2;
  static inline final OP_HOLE = 3;
  static inline final OP_FUSE = 4;
  static inline final OP_CUT = 5;
  static inline final OP_COMMON = 6;
  static inline final OP_TRANSLATE = 7;
  static inline final OP_TRANSFORM = 8;
  static inline final OP_SPHERE = 9;
  static inline final OP_FILLET_ALL = 10;
  static inline final OP_CHAMFER_ALL = 11;
  static inline final OP_EXTRUDE = 12;
  static inline final OP_REVOLVE = 13;
  static inline final OP_LINEAR_PATTERN = 14;
  static inline final OP_CIRCULAR_PATTERN = 15;
  static inline final NO_INPUT = -1;
  static inline final FLAG_STRICT_BREP_OPS = 2;
  static inline final FLAG_CIRCULAR_NO_ORIENT = 1;
  static inline final MAX_PATTERN_INSTANCES = 256;
  static inline final DEFAULT_PROFILE_SEGMENTS = 64;

  /** Compile a single-part `Blueprint` into a CadKit `Part` and concrete 3D port frames. */
  public static function compile(blueprint:Blueprint,
      ?assetResolver:String->Result<String, String>):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, null, assetResolver, 16, []);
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
        final lowered = switch FeatureGraphLowerer.tryLowerSource(effectiveSource) {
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
          final childPreview = switch compileFastPreviewInternal(childBp, registry, circularSegments, strictBrepOps,
            maxDepth - 1, nextStack, inPassCache) {
              case Ok(m): m;
              case Err(e): return Err(e);
            };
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

  static function executeManifoldFastPreview(componentId:String, version:String, hash:String,
      features:ReadonlyArray<BlueprintFeature>, tagPrefix:String, explicitOutputId:Null<String>,
      circularSegments:Int, strictBrepOps:Bool):Result<FastPreviewMesh, String> {
    final built = try buildFeatureGraphOps(componentId, features, tagPrefix, explicitOutputId,
      circularSegments);
    final flags = strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
    try {
      if (built.profileLoopCounts.length == 0) {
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
        built.profileLoopCounts, built.outputOpIndex, flags, circularSegments);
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
      into a CadKit `Part` and concrete 3D port frames. */
  public static function compileWithRegistry(blueprint:Blueprint, registry:ComponentRegistry,
      ?assetResolver:String->Result<String, String>, maxDepth:Int = 16):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, registry, assetResolver, maxDepth, []);
  }

  static function compileInternal(blueprint:Blueprint, registry:Null<ComponentRegistry>,
      assetResolver:Null<String->Result<String, String>>, maxDepth:Int,
      activeStack:Array<String>):Result<CompiledBlueprint, String> {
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
      if (p != null) p.close();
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
            final childCompiled = switch compileInternal(childBp, registry, assetResolver, maxDepth - 1, nextStack) {
              case Ok(c): c;
              case Err(e):
                closeOwned();
                return Err(e);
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
      assetResolver:Null<String->Result<String, String>>):Result<Part, String> {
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

  static function makeFeatureOp(opcode:Int, target:Int = NO_INPUT, tool:Int = NO_INPUT):CadKit.FeatureOp {
    final op = new CadKit.FeatureOp();
    op.set_opcode(opcode);
    op.set_flags(0);
    op.set_target(target);
    op.set_tool(tool);
    return op;
  }

  static function boxAlignStart(size:Float, align:String):Result<Float, String> {
    return switch align {
      case "min": Ok(0.0);
      case "centre": Ok(-size * 0.5);
      case "max": Ok(-size);
      default: Err('unknown block alignment: $align');
    };
  }

  static function packBoxOp(fields:Map<String, Value>, owner:String):Result<CadKit.FeatureOp, String> {
    final sx = try requireLength(fields, ["x", "width"], owner);
    final sy = try requireLength(fields, ["y", "depth"], owner);
    final sz = try requireLength(fields, ["z", "height", "length"], owner);
    if (!(sx > 0.0 && sy > 0.0 && sz > 0.0)) {
      return Err('$owner needs positive sizes: $sx x $sy x $sz');
    }
    final align = readStringList(fields, ["align"]) ?? ["centre", "centre", "min"];
    if (align.length != 3) return Err('$owner needs one alignment per axis');
    final startX = try boxAlignStart(sx, align[0]);
    final startY = try boxAlignStart(sy, align[1]);
    final startZ = try boxAlignStart(sz, align[2]);
    final ox = readLength(fields, ["ox", "origin_x", "cx"], 0.0);
    final oy = readLength(fields, ["oy", "origin_y", "cy"], 0.0);
    final oz = readLength(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
    final op = makeFeatureOp(OP_BOX);
    op.set_a(Geometry.vec3(startX + ox, startY + oy, startZ + oz));
    op.set_b(Geometry.vec3(sx, sy, sz));
    return Ok(op);
  }

  static function buildFeatureGraphOps(componentId:String,
      features:ReadonlyArray<BlueprintFeature>,
      tagPrefix:String,
      explicitOutputId:Null<String>,
      circularSegments:Int = 0):Result<{
        ops:Array<CadKit.FeatureOp>,
        profileXy:Array<Float>,
        profileLoopCounts:Array<Int>,
        tags:Array<String>,
        idToOpIndex:Map<String, Int>,
        consumed:Map<Int, Bool>,
        outputOpIndex:Int
      }, String> {
    if (features.length == 0) return Err('FeatureGraph for "$componentId" has no features');

    final defaultCurveSegs = circularSegments > 0 ? circularSegments : DEFAULT_PROFILE_SEGMENTS;

    final ops:Array<CadKit.FeatureOp> = [];
    final profileXy:Array<Float> = [];
    final profileLoopCounts:Array<Int> = [];
    final tags:Array<String> = [];
    final idToOpIndex = new Map<String, Int>();
    final consumed = new Map<Int, Bool>();
    var lastSolidIdx = -1;

    for (f in features) {
      final kind = f.kind.trim().toLowerCase();
      final fields = f.fields;
      var opIndex = -1;

      switch kind {
        case "box", "block":
          final op = try packBoxOp(fields, 'feature "${f.id}"');
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "cylinder":
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph cylinder "${f.id}" requires radius or diameter');
          };
          final fromVal = readLength(fields, ["from", "zMin"], 0.0);
          final toOpt = readOptionalLength(fields, ["to"]);
          final hOpt = readOptionalLength(fields, ["height", "length"]);
          final toVal = if (toOpt != null) toOpt else if (hOpt != null) fromVal + hOpt else {
            return Err('FeatureGraph cylinder "${f.id}" requires height, length, or to');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axis = try readVector(fields, ["axis"], Vector.Z(), 'cylinder "${f.id}" axis');
          final op = makeFeatureOp(OP_CYLINDER);
          op.set_a(Geometry.vec3(ox, oy, oz));
          op.set_b(Geometry.vec3(axis.x, axis.y, axis.z));
          op.set_p0(fromVal);
          op.set_p1(toVal);
          op.set_p2(radius);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "sphere":
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph sphere "${f.id}" requires radius or diameter');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x", "cx"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y", "cy"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z", "cz"], 0.0);
          final op = makeFeatureOp(OP_SPHERE);
          op.set_a(Geometry.vec3(ox, oy, oz));
          op.set_p0(radius);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          final opName = kind == "boolean" ? (readString(fields, ["operation"]) ?? "fuse") : kind;
          final opcode = switch opName.toLowerCase() {
            case "fuse", "add", "union": OP_FUSE;
            case "cut", "subtract": OP_CUT;
            case "common", "intersect": OP_COMMON;
            case other:
              return Err('FeatureGraph boolean "${f.id}" has unknown operation "$other"');
          };
          final firstId = readString(fields, ["first", "target"]);
          final secondId = readString(fields, ["second", "tool"]);
          final firstIdx = firstId != null ? (idToOpIndex.get(firstId) ?? -1) : lastSolidIdx;
          if (firstIdx < 0) {
            return Err('FeatureGraph $kind "${f.id}" missing base feature');
          }
          var secondIdx = -1;
          if (secondId != null) {
            secondIdx = idToOpIndex.get(secondId) ?? -1;
          } else if (readOptionalLength(fields, ["x", "width"]) != null) {
            final toolBox = try packBoxOp(fields, 'feature "${f.id}"');
            secondIdx = ops.length;
            ops.push(toolBox);
            tags.push("");
          }
          if (secondIdx < 0) {
            return Err('FeatureGraph $kind "${f.id}" missing tool/second feature "$secondId"');
          }
          consumed.set(firstIdx, true);
          consumed.set(secondIdx, true);
          opIndex = ops.length;
          ops.push(makeFeatureOp(opcode, firstIdx, secondIdx));
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "hole":
          final targetId = readString(fields, ["target", "first"]);
          final targetIdx = targetId != null ? (idToOpIndex.get(targetId) ?? -1) : lastSolidIdx;
          if (targetIdx < 0) {
            return Err('FeatureGraph hole "${f.id}" requires a target solid');
          }
          final rOpt = readOptionalLength(fields, ["radius"]);
          final dOpt = readOptionalLength(fields, ["diameter"]);
          final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
            return Err('FeatureGraph hole "${f.id}" requires diameter or radius');
          };
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axis = try readVector(fields, ["axis"], Vector.Z(), 'hole "${f.id}" axis');
          final depthOpt = readOptionalLength(fields, ["depth", "length", "height"]);
          final fromVal = readLength(fields, ["from"], depthOpt == null ? -1000.0 : 0.0);
          final toVal = readLength(fields, ["to"], depthOpt ?? 1000.0);
          final op = makeFeatureOp(OP_HOLE, targetIdx);
          op.set_a(Geometry.vec3(ox, oy, oz));
          op.set_b(Geometry.vec3(axis.x, axis.y, axis.z));
          op.set_p0(fromVal);
          op.set_p1(toVal);
          op.set_p2(radius);
          consumed.set(targetIdx, true);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "place", "translate":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph place "${f.id}" missing source feature');
          }
          final ox = readLength(fields, ["x", "ox", "dx"], 0.0);
          final oy = readLength(fields, ["y", "oy", "dy"], 0.0);
          final oz = readLength(fields, ["z", "oz", "dz"], 0.0);
          final hasXAxis = fields.exists("x_axis");
          final hasZAxis = fields.exists("z_axis");
          if (hasXAxis || hasZAxis) {
            final xDir = try readVector(fields, ["x_axis"], Vector.X(), 'place "${f.id}" x_axis');
            final zDir = try readVector(fields, ["z_axis"], Vector.Z(), 'place "${f.id}" z_axis');
            final op = makeFeatureOp(OP_TRANSFORM, srcIdx);
            op.set_a(Geometry.vec3(ox, oy, oz));
            op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
            op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
            consumed.set(srcIdx, true);
            opIndex = ops.length;
            ops.push(op);
            tags.push(f.id != "" ? tagPrefix + f.id : "");
          } else {
            final op = makeFeatureOp(OP_TRANSLATE, srcIdx);
            op.set_a(Geometry.vec3(ox, oy, oz));
            consumed.set(srcIdx, true);
            opIndex = ops.length;
            ops.push(op);
            tags.push(f.id != "" ? tagPrefix + f.id : "");
          }

        case "fillet":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph fillet "${f.id}" missing source feature');
          }
          final radius = try requireLength(fields, ["radius"], 'feature "${f.id}"');
          final op = makeFeatureOp(OP_FILLET_ALL, srcIdx);
          op.set_p0(radius);
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "chamfer":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph chamfer "${f.id}" missing source feature');
          }
          final distance = try requireLength(fields, ["distance"], 'feature "${f.id}"');
          final op = makeFeatureOp(OP_CHAMFER_ALL, srcIdx);
          op.set_p0(distance);
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "extrude":
          final outerLoop = try readProfileLoop(fields, false, defaultCurveSegs, 'extrude "${f.id}"');
          final holeLoops:Array<Array<{x:Float, y:Float}>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (idx in 0...items.length) {
                holeLoops.push(try readHoleLoop(items[idx], defaultCurveSegs, 'extrude "${f.id}" holes[$idx]'));
              }
            } else {
              return Err('FeatureGraph extrude "${f.id}" holes must be a list of 2D point loops or shape descriptors');
            }
          }
          final shapeKindOpt = readString(fields, ["shape"]);
          final extrudeHeightKeys = if (shapeKindOpt != null) {
            switch shapeKindOpt.trim().toLowerCase() {
              case "rect", "rectangle", "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "length"];
              case "slot", "capsule", "stadium":
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "height"];
              default:
                ["amount", "depth", "thickness", "extrudeHeight", "extrude_height", "height", "length"];
            }
          } else {
            ["height", "amount", "depth", "thickness", "length"];
          };
          final height = try requireLength(fields, extrudeHeightKeys, 'extrude "${f.id}"');
          if (!Math.isFinite(height) || Math.abs(height) <= 1e-12) {
            return Err('FeatureGraph extrude "${f.id}" requires finite nonzero height');
          }
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final zDir = try readVector(fields, ["axis", "zAxis", "z_axis", "normal"], Vector.Z(),
            'extrude "${f.id}" axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis");
          final xDir = if (hasXAxis) {
            try readVector(fields, ["xAxis", "x_axis"], Vector.X(), 'extrude "${f.id}" xAxis');
          } else {
            canonicalPerpendicularX(zDir);
          };
          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, normalizeLoopWinding(outerLoop, true));
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, normalizeLoopWinding(holeLoop, false));
          final op = makeFeatureOp(OP_EXTRUDE);
          op.set_a(Geometry.vec3(ox, oy, oz));
          op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
          op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
          op.set_p0(height);
          op.set_profileLoopOffset(loopOffset);
          op.set_profileLoopCount(1 + holeLoops.length);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "revolve":
          final outerLoop = try readProfileLoop(fields, false, defaultCurveSegs, 'revolve "${f.id}"');
          final holeLoops:Array<Array<{x:Float, y:Float}>> = [];
          final holesVal = fields.get("holes");
          if (holesVal != null) {
            if (holesVal is List(items)) {
              for (idx in 0...items.length) {
                holeLoops.push(try readHoleLoop(items[idx], defaultCurveSegs, 'revolve "${f.id}" holes[$idx]'));
              }
            } else {
              return Err('FeatureGraph revolve "${f.id}" holes must be a list of 2D point loops or shape descriptors');
            }
          }
          final angleDeg = try readOptionalAngleDeg(fields, ["angle", "angleDeg", "angle_deg"], 360.0,
            'revolve "${f.id}" angle');
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
            return Err('FeatureGraph revolve "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
          }
          final segs = readOptionalLength(fields, ["segments", "circularSegments", "circular_segments"]) ?? 0.0;
          final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
          final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
          final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
          final axisDir = try readVector(fields, ["axis", "zAxis", "z_axis"], Vector.Z(), 'revolve "${f.id}" axis');
          final hasXAxis = fields.exists("xAxis") || fields.exists("x_axis") || fields.exists("radialAxis")
            || fields.exists("radial_axis");
          final xDir = if (hasXAxis) {
            try readVector(fields, ["xAxis", "x_axis", "radialAxis", "radial_axis"], Vector.X(),
              'revolve "${f.id}" xAxis');
          } else {
            new Vector(0.0, 0.0, 0.0);
          };
          final loopOffset = profileLoopCounts.length;
          appendProfileLoop(profileXy, profileLoopCounts, normalizeLoopWinding(outerLoop, true));
          for (holeLoop in holeLoops)
            appendProfileLoop(profileXy, profileLoopCounts, normalizeLoopWinding(holeLoop, false));
          final op = makeFeatureOp(OP_REVOLVE);
          op.set_a(Geometry.vec3(ox, oy, oz));
          op.set_b(Geometry.vec3(axisDir.x, axisDir.y, axisDir.z));
          op.set_c(Geometry.vec3(xDir.x, xDir.y, xDir.z));
          op.set_p0(angleDeg);
          op.set_p1(segs);
          op.set_profileLoopOffset(loopOffset);
          op.set_profileLoopCount(1 + holeLoops.length);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "linear_pattern", "linearpattern", "linear-pattern":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph linear_pattern "${f.id}" missing source feature');
          }
          final count1 = try requireCount(fields, ["count", "count_x", "count1"], 'linear_pattern "${f.id}"');
          final count2 = try readOptionalCount(fields, ["count_y", "count2", "secondCount", "second_count", "rows"], 1,
            'linear_pattern "${f.id}"');
          if (count1 * count2 > MAX_PATTERN_INSTANCES) {
            return Err('FeatureGraph linear_pattern "${f.id}" total instances (${count1 * count2}) exceeds maximum $MAX_PATTERN_INSTANCES');
          }
          final step1 = try readLinearStep(fields, ["step", "step1", "delta"], ["direction"], ["spacing"],
            ["dx", "dy", "dz"], count1 > 1, 'linear_pattern "${f.id}" step');
          final step2 = try readLinearStep(fields, ["step2", "step_y"], [
            "direction2",
            "secondDirection",
            "second_direction"
          ],
            ["spacing2", "secondSpacing", "second_spacing"], [], count2 > 1, 'linear_pattern "${f.id}" step2');
          final explicitOffset = try readRawVec3(fields, ["offset", "baseOffset", "base_offset"],
            new Vector(0.0, 0.0, 0.0),
            'linear_pattern "${f.id}" offset');
          final centered = readBool(fields, ["centered", "centred"], false);
          final baseOffset = if (centered) {
            explicitOffset.subtract(step1.scale(0.5 * (count1 - 1))).subtract(step2.scale(0.5 * (count2 - 1)));
          } else {
            explicitOffset;
          };
          final op = makeFeatureOp(OP_LINEAR_PATTERN, srcIdx);
          op.set_a(Geometry.vec3(step1.x, step1.y, step1.z));
          op.set_b(Geometry.vec3(step2.x, step2.y, step2.z));
          op.set_c(Geometry.vec3(baseOffset.x, baseOffset.y, baseOffset.z));
          op.set_p0(count1);
          op.set_p1(count2);
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        case "circular_pattern", "circularpattern", "circular-pattern", "polar_pattern":
          final srcId = readString(fields, ["source", "target"]);
          final srcIdx = srcId != null ? (idToOpIndex.get(srcId) ?? -1) : lastSolidIdx;
          if (srcIdx < 0) {
            return Err('FeatureGraph circular_pattern "${f.id}" missing source feature');
          }
          final count = try requireCount(fields, ["count"], 'circular_pattern "${f.id}"');
          final origin = if (fields.exists("origin")) {
            try readRawVec3(fields, ["origin"], new Vector(0.0, 0.0, 0.0), 'circular_pattern "${f.id}" origin');
          } else {
            new Vector(readLength(fields, ["x", "ox", "origin_x"], 0.0),
              readLength(fields, ["y", "oy", "origin_y"], 0.0),
              readLength(fields, ["z", "oz", "origin_z"], 0.0));
          };
          final axisDir = try readVector(fields, ["axis"], Vector.Z(), 'circular_pattern "${f.id}" axis');
          final angleDeg = try readOptionalAngleDeg(fields, ["angle", "angle_deg", "angleDeg", "span"], 360.0,
            'circular_pattern "${f.id}" angle');
          if (!Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0 + 1e-9) {
            return Err('FeatureGraph circular_pattern "${f.id}" angle must be in (0, 360] degrees (got $angleDeg)');
          }
          final startAngleDeg = try readOptionalAngleDeg(fields, ["startAngle", "start_angle", "start"], 0.0,
            'circular_pattern "${f.id}" startAngle');
          if (!Math.isFinite(startAngleDeg)) {
            return Err('FeatureGraph circular_pattern "${f.id}" startAngle must be finite');
          }
          final radius = readLength(fields, ["radius"], 0.0);
          if (!Math.isFinite(radius) || radius < 0.0) {
            return Err('FeatureGraph circular_pattern "${f.id}" radius must be finite and >= 0');
          }
          final hasRadial = fields.exists("radial");
          final radialDir = if (hasRadial) {
            try readVector(fields, ["radial"], Vector.X(), 'circular_pattern "${f.id}" radial');
          } else {
            new Vector(0.0, 0.0, 0.0);
          };
          final orient = readBool(fields, ["orient"], true);
          final op = makeFeatureOp(OP_CIRCULAR_PATTERN, srcIdx);
          op.set_flags(orient ? 0 : FLAG_CIRCULAR_NO_ORIENT);
          op.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
          op.set_b(Geometry.vec3(axisDir.x, axisDir.y, axisDir.z));
          op.set_c(Geometry.vec3(radialDir.x, radialDir.y, radialDir.z));
          op.set_p0(count);
          op.set_p1(angleDeg);
          op.set_p2(startAngleDeg);
          op.set_p3(radius);
          consumed.set(srcIdx, true);
          opIndex = ops.length;
          ops.push(op);
          tags.push(f.id != "" ? tagPrefix + f.id : "");

        default:
          return Err('FeatureGraph "$componentId" has unsupported feature kind "${f.kind}"');
      }

      if (f.id != "") {
        idToOpIndex.set(f.id, opIndex);
      }
      lastSolidIdx = opIndex;
    }

    if (lastSolidIdx < 0) {
      return Err('FeatureGraph for "$componentId" produced no solid feature');
    }

    var outputOpIndex = -1;
    if (explicitOutputId != null) {
      final resolvedOut = idToOpIndex.get(explicitOutputId);
      if (resolvedOut == null) {
        return Err('FeatureGraph "$componentId" unknown output feature "$explicitOutputId"');
      }
      outputOpIndex = resolvedOut;
    }

    return Ok({
      ops: ops,
      profileXy: profileXy,
      profileLoopCounts: profileLoopCounts,
      tags: tags,
      idToOpIndex: idToOpIndex,
      consumed: consumed,
      outputOpIndex: outputOpIndex
    });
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
    final hasProfiles = built.profileLoopCounts.length > 0;
    try {
      if (exportIndices.length == 0) {
        final handle = if (hasProfiles) {
          CadKit.featureGraphExecuteWithProfilesChecked(ops, built.profileXy, built.profileLoopCounts, featureTags,
            outputOpIndex, 0);
        } else {
          CadKit.featureGraphExecuteChecked(ops, featureTags, outputOpIndex, 0);
        };
        return Ok({
          part: new Part(Shape.fromOwnedHandle(handle)),
          exportedById: new Map(),
          finalFeatureIds: finalFeatureIds
        });
      }

      final batch = if (hasProfiles) {
        CadKit.featureGraphExecuteBatchWithProfilesChecked(ops, built.profileXy, built.profileLoopCounts, featureTags,
          outputOpIndex, 0, exportIndices);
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
      for (c in pool) if (c.radius < minR) minR = c.radius;
      final winners = [for (c in pool) if (Math.abs(c.radius - minR) <= 1e-4) c.index];
      if (winners.length != 1)
        return Err('axial selector "$spec" matched ${winners.length} faces with minimum radius');
      return Ok(shape.subshape(CadKit.ShapeKind.Face, winners[0]));
    }
    if (qualifier == "max_radius" || qualifier == "outer") {
      var maxR = pool[0].radius;
      for (c in pool) if (c.radius > maxR) maxR = c.radius;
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

  static function requireLength(fields:Map<String, Value>, keys:Array<String>, owner:String):Result<Float, String> {
    final found = readOptionalLength(fields, keys);
    if (found == null) return Err('$owner missing required length field (${keys.join("/")})');
    return Ok(found);
  }

  static function readLength(fields:Map<String, Value>, keys:Array<String>, fallback:Float):Float
    return readOptionalLength(fields, keys) ?? fallback;

  static function readOptionalLength(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      switch v {
        case Number(n, dim) if (dim == "" || dim == "length"): return n;
        default:
      }
    }
    return null;
  }

  static function readString(fields:Map<String, Value>, keys:Array<String>):Null<String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Text(s)) {
        return s;
      }
    }
    return null;
  }

  static function readStringList(fields:Map<String, Value>, keys:Array<String>):Null<Array<String>> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is List(items)) {
        final out:Array<String> = [];
        for (item in items) switch item {
          case Text(s): out.push(s);
          default: return null;
        }
        return out;
      }
    }
    return null;
  }

  static function readVector(fields:Map<String, Value>, keys:Array<String>, fallback:Vector,
      owner:String):Result<Vector, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case List(items) if (items.length == 3):
          final nums:Array<Float> = [];
          for (item in items) switch item {
            case Number(n, _): nums.push(n);
            default: return Err('$owner requires numeric components');
          }
          final vec = new Vector(nums[0], nums[1], nums[2]);
          if (vec.length() < 1e-12) Err('$owner must not be zero') else Ok(vec.normalized());
        default: Err('$owner must be a 3-element vector');
      };
    }
    return Ok(fallback);
  }

  static function canonicalPerpendicularX(zDir:Vector):Vector {
    final helper = Math.abs(zDir.z) < 0.9 ? new Vector(0.0, 0.0, 1.0) : new Vector(1.0, 0.0, 0.0);
    return helper.subtract(zDir.scale(helper.dot(zDir))).normalized();
  }

  static function appendProfileLoop(profileXy:Array<Float>, profileLoopCounts:Array<Int>,
      pts:Array<{x:Float, y:Float}>):Void {
    profileLoopCounts.push(pts.length);
    for (pt in pts) {
      profileXy.push(pt.x);
      profileXy.push(pt.y);
    }
  }

  static function readPoint2DList(value:Value, owner:String,
      curveSegments:Int = DEFAULT_PROFILE_SEGMENTS):Result<Array<{
        x:Float,
        y:Float
      }>, String> {
    final items = switch value {
      case List(arr): arr;
      default: return Err('$owner must be a list of [x, y] or [x, y, bulge] vertices');
    };
    final rawPts:Array<{x:Float, y:Float, bulge:Float}> = [];
    for (i in 0...items.length) {
      switch items[i] {
        case List(pair) if (pair.length == 2 || pair.length == 3):
          final x = switch pair[0] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final y = switch pair[1] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final bulge = if (pair.length == 3) {
            switch pair[2] {
              case Number(n, dim) if (dim == ""): n;
              default: return Err('$owner[$i] bulge must be a dimensionless number');
            }
          } else 0.0;
          if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(bulge)) {
            return Err('$owner[$i] coordinates and bulge must be finite');
          }
          rawPts.push({x: x, y: y, bulge: bulge});
        default:
          return Err('$owner[$i] must be a 2-element [x, y] or 3-element [x, y, bulge] list');
      }
    }
    if (rawPts.length >= 2) {
      final first = rawPts[0];
      final last = rawPts[rawPts.length - 1];
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      if (dx * dx + dy * dy <= 1e-18) rawPts.pop();
    }
    if (rawPts.length < 2) {
      return Err('$owner requires at least 2 distinct vertices (3 for straight polygons)');
    }

    var hasBulge = false;
    for (pt in rawPts) {
      if (Math.abs(pt.bulge) > 1e-9) {
        hasBulge = true;
        break;
      }
    }
    final pts = if (hasBulge) {
      tessellateBulgeLoop(rawPts, curveSegments);
    } else {
      [for (pt in rawPts) {x: pt.x, y: pt.y}];
    };
    if (pts.length < 3) {
      return Err('$owner requires at least 3 distinct vertices');
    }
    return Ok(pts);
  }

  static function tessellateBulgeLoop(rawPts:Array<{x:Float, y:Float, bulge:Float}>,
      segs:Int):Array<{x:Float, y:Float}> {
    final effectiveSegs = segs < 8 ? 8 : (segs > 512 ? 512 : segs);
    final out:Array<{x:Float, y:Float}> = [];
    final n = rawPts.length;
    for (i in 0...n) {
      final p0 = rawPts[i];
      final p1 = rawPts[(i + 1) % n];
      out.push({x: p0.x, y: p0.y});
      final b = p0.bulge;
      if (Math.abs(b) <= 1e-9) continue;
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final chord = Math.sqrt(dx * dx + dy * dy);
      if (chord <= 1e-12) continue;
      final sweep = 4.0 * Math.atan(b);
      final radius = chord * (1.0 + b * b) / (4.0 * Math.abs(b));
      final mx = (p0.x + p1.x) * 0.5;
      final my = (p0.y + p1.y) * 0.5;
      final nx = -dy / chord;
      final ny = dx / chord;
      final d = chord * (1.0 - b * b) / (4.0 * b);
      final cx = mx + nx * d;
      final cy = my + ny * d;
      final a0 = Math.atan2(p0.y - cy, p0.x - cx);
      var arcSteps = Math.ceil(Math.abs(sweep) / (2.0 * Math.PI) * effectiveSegs);
      if (arcSteps < 2) arcSteps = 2;
      if (arcSteps > 512) arcSteps = 512;
      for (k in 1...arcSteps) {
        final ang = a0 + sweep * (k / arcSteps);
        out.push({x: cx + radius * Math.cos(ang), y: cy + radius * Math.sin(ang)});
      }
    }
    return out;
  }

  static function resolveCurveSegments(fields:Map<String, Value>, fallbackSegs:Int,
      owner:String):Result<Int, String> {
    final raw = readOptionalLength(fields, ["segments", "circularSegments", "circular_segments"]);
    if (raw == null) return Ok(fallbackSegs > 0 ? fallbackSegs : DEFAULT_PROFILE_SEGMENTS);
    if (!Math.isFinite(raw) || raw < 3.0 || raw > 4096.0) {
      return Err('$owner segments must be in [3, 4096]');
    }
    return Ok(Math.round(raw));
  }

  static function readProfileLoop(fields:Map<String, Value>, allowXYOffset:Bool, defaultSegs:Int,
      owner:String):Result<Array<{
        x:Float,
        y:Float
      }>, String> {
    final segs = try resolveCurveSegments(fields, defaultSegs, owner);
    final ptsVal = fields.get("points");
    if (ptsVal != null) {
      return readPoint2DList(ptsVal, '$owner points', segs);
    }
    final shapeVal = readString(fields, ["shape"]);
    if (shapeVal != null) {
      return tessellateShape2D(shapeVal, fields, allowXYOffset, segs, owner);
    }
    final profVal = fields.get("profile");
    if (profVal != null) {
      return switch profVal {
        case Record(rec): readProfileLoop(rec, true, segs, '$owner profile');
        case Text(shapeName): tessellateShape2D(shapeName, fields, allowXYOffset, segs, owner);
        default: Err('$owner profile must be a shape name or profile descriptor record');
      };
    }
    return Err('$owner requires points or shape ("rounded_rect", "slot", "circle", "rect")');
  }

  static function readHoleLoop(item:Value, defaultSegs:Int, owner:String):Result<Array<{x:Float, y:Float}>, String> {
    return switch item {
      case List(_): readPoint2DList(item, owner, defaultSegs);
      case Record(rec): readProfileLoop(rec, true, defaultSegs, owner);
      default: Err('$owner must be a 2D point loop or shape descriptor record');
    };
  }

  static function tessellateShape2D(shapeKind:String, fields:Map<String, Value>, allowXYOffset:Bool,
      segs:Int, owner:String):Result<Array<{
        x:Float,
        y:Float
      }>, String> {
    final effectiveSegs = segs < 8 ? 8 : (segs > 512 ? 512 : segs);
    final cx = allowXYOffset
      ? readLength(fields, ["cx", "x", "ox", "offset_x"], 0.0)
      : readLength(fields, ["cx", "offset_x", "offset_r"], 0.0);
    final cy = allowXYOffset
      ? readLength(fields, ["cy", "y", "oy", "offset_y"], 0.0)
      : readLength(fields, ["cy", "offset_y", "offset_z"], 0.0);
    if (!Math.isFinite(cx) || !Math.isFinite(cy)) {
      return Err('$owner shape center offset must be finite');
    }
    final rotKeys = allowXYOffset
      ? ["rotation", "rot", "angle", "shapeAngle", "shape_angle"]
      : ["rotation", "rot", "shapeAngle", "shape_angle"];
    final rotDeg = try readOptionalAngleDeg(fields, rotKeys, 0.0, '$owner rotation');
    if (!Math.isFinite(rotDeg)) return Err('$owner rotation must be finite');

    final localPts:Array<{x:Float, y:Float}> = switch shapeKind.trim().toLowerCase() {
      case "rect", "rectangle":
        final w = try requireLength(fields, ["width", "w"], '$owner rect');
        final h = try requireLength(fields, ["height", "h"], '$owner rect');
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
          return Err('$owner rect requires positive width and height');
        }
        final hx = w * 0.5;
        final hy = h * 0.5;
        [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];

      case "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
        final w = try requireLength(fields, ["width", "w"], '$owner rounded_rect');
        final h = try requireLength(fields, ["height", "h"], '$owner rounded_rect');
        final r = readLength(fields, ["radius", "corner_radius", "cornerRadius", "r"], 0.0);
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || !Math.isFinite(r) || r < 0.0) {
          return Err('$owner rounded_rect requires positive width/height and non-negative radius');
        }
        if (r <= 1e-9) {
          final hx = w * 0.5;
          final hy = h * 0.5;
          [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) {
            return Err('$owner rounded_rect radius ($r) must be less than half min($w, $h)');
          }
          tessellateRoundedRect(w, h, r, effectiveSegs);
        }

      case "slot", "capsule", "stadium":
        final lenOpt = readOptionalLength(fields, ["length", "l"]);
        final wOpt = readOptionalLength(fields, ["width", "w"]);
        final hOpt = readOptionalLength(fields, ["height", "h"]);
        var slotLength = 0.0;
        var slotWidth = 0.0;
        if (lenOpt != null) {
          final resolvedW = wOpt ?? hOpt;
          if (resolvedW == null) return Err('$owner slot requires width along with length');
          slotLength = lenOpt;
          slotWidth = resolvedW;
        } else if (wOpt != null && hOpt != null) {
          slotLength = wOpt;
          slotWidth = hOpt;
        } else {
          return Err('$owner slot requires length and width');
        }
        if (!Math.isFinite(slotLength) || !Math.isFinite(slotWidth) || slotWidth <= 0.0
          || slotLength < slotWidth - 1e-9) {
          return Err('$owner slot requires positive width and length >= width');
        }
        if (slotLength <= slotWidth + 1e-9) {
          tessellateCircle(slotWidth * 0.5, effectiveSegs);
        } else {
          tessellateSlot(slotLength, slotWidth, effectiveSegs);
        }

      case "circle":
        final rOpt = readOptionalLength(fields, ["radius", "r"]);
        final dOpt = readOptionalLength(fields, ["diameter", "d"]);
        final r = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
          return Err('$owner circle requires radius or diameter');
        };
        if (!Math.isFinite(r) || r <= 0.0) {
          return Err('$owner circle requires positive radius');
        }
        tessellateCircle(r, effectiveSegs);

      case other:
        return Err('$owner unsupported 2D profile shape "$other"');
    };

    if (Math.abs(rotDeg) <= 1e-12 && cx == 0.0 && cy == 0.0) {
      return Ok(localPts);
    }
    final rotRad = rotDeg * (Math.PI / 180.0);
    final cosR = Math.cos(rotRad);
    final sinR = Math.sin(rotRad);
    final transformed:Array<{x:Float, y:Float}> = [];
    for (pt in localPts) {
      transformed.push({
        x: cx + pt.x * cosR - pt.y * sinR,
        y: cy + pt.x * sinR + pt.y * cosR
      });
    }
    return Ok(transformed);
  }

  /** Deterministic CCW rounded-rectangle loop hitting exact cardinal tangent points. */
  public static function tessellateRoundedRect(width:Float, height:Float, radius:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final hx = width * 0.5;
    final hy = height * 0.5;
    var qSegs = Math.round(segs / 4.0);
    if (qSegs < 2) qSegs = 2;
    final corners = [
      {cx: hx - radius, cy: -hy + radius, a0: -Math.PI * 0.5},
      {cx: hx - radius, cy: hy - radius, a0: 0.0},
      {cx: -hx + radius, cy: hy - radius, a0: Math.PI * 0.5},
      {cx: -hx + radius, cy: -hy + radius, a0: Math.PI}
    ];
    final pts:Array<{x:Float, y:Float}> = [];
    for (corner in corners) {
      for (k in 0...(qSegs + 1)) {
        final ang = corner.a0 + (Math.PI * 0.5) * (k / qSegs);
        pts.push({x: corner.cx + radius * Math.cos(ang), y: corner.cy + radius * Math.sin(ang)});
      }
    }
    return pts;
  }

  /** Deterministic CCW horizontal slot (capsule) loop hitting exact ±length/2 and ±width/2 bounds. */
  public static function tessellateSlot(length:Float, width:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final r = width * 0.5;
    final c = (length - width) * 0.5;
    // Always even so halfSegs/2 lands exactly on angles 0 and pi.
    var halfSegs = ((segs + 3) >> 2) * 2;
    if (halfSegs < 4) halfSegs = 4;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...(halfSegs + 1)) {
      final ang = -Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push({x: c + r * Math.cos(ang), y: r * Math.sin(ang)});
    }
    for (k in 0...(halfSegs + 1)) {
      final ang = Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push({x: -c + r * Math.cos(ang), y: r * Math.sin(ang)});
    }
    return pts;
  }

  /** Deterministic CCW circle loop with vertex count divisible by 4 for exact cardinal bounds. */
  public static function tessellateCircle(radius:Float,
      segs:Int = DEFAULT_PROFILE_SEGMENTS):Array<{x:Float, y:Float}> {
    var n = ((segs + 3) >> 2) * 4;
    if (n < 8) n = 8;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final ang = 2.0 * Math.PI * k / n;
      pts.push({x: radius * Math.cos(ang), y: radius * Math.sin(ang)});
    }
    return pts;
  }

  static function signedArea2D(pts:Array<{x:Float, y:Float}>):Float {
    var sum = 0.0;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  static function normalizeLoopWinding(pts:Array<{x:Float, y:Float}>,
      wantCcw:Bool):Array<{x:Float, y:Float}> {
    final area = signedArea2D(pts);
    final reverse = wantCcw ? (area < 0.0) : (area > 0.0);
    if (!reverse) return pts;
    final out:Array<{x:Float, y:Float}> = [];
    var i = pts.length - 1;
    while (i >= 0) {
      out.push(pts[i]);
      i--;
    }
    return out;
  }

  static function readBool(fields:Map<String, Value>, keys:Array<String>, fallback:Bool):Bool {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      if (v is Boolean(b)) return b;
    }
    return fallback;
  }

  static function requireCount(fields:Map<String, Value>, keys:Array<String>, owner:String):Result<Int, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Number(n, dim) if (dim == "" && Math.isFinite(n) && Math.floor(n) == n && n >= 1.0
          && n <= MAX_PATTERN_INSTANCES):
          Ok(n.toInt());
        default:
          Err('$owner count must be an integer in [1, $MAX_PATTERN_INSTANCES]');
      };
    }
    return Err('$owner missing required count field');
  }

  static function readOptionalCount(fields:Map<String, Value>, keys:Array<String>, fallback:Int,
      owner:String):Result<Int, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Number(n, dim) if (dim == "" && Math.isFinite(n) && Math.floor(n) == n && n >= 1.0
          && n <= MAX_PATTERN_INSTANCES):
          Ok(n.toInt());
        default:
          Err('$owner count must be an integer in [1, $MAX_PATTERN_INSTANCES]');
      };
    }
    return Ok(fallback);
  }

  static function readRawVec3(fields:Map<String, Value>, keys:Array<String>, fallback:Vector,
      owner:String):Result<Vector, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case List(items) if (items.length == 3):
          final nums:Array<Float> = [];
          for (item in items) switch item {
            case Number(n, dim) if ((dim == "" || dim == "length") && Math.isFinite(n)):
              nums.push(n);
            default:
              return Err('$owner requires 3 finite numeric components');
          }
          Ok(new Vector(nums[0], nums[1], nums[2]));
        default:
          Err('$owner must be a 3-element vector');
      };
    }
    return Ok(fallback);
  }

  static function readLinearStep(fields:Map<String, Value>, vecKeys:Array<String>, dirKeys:Array<String>,
      spacingKeys:Array<String>, scalarKeys:Array<String>, required:Bool,
      owner:String):Result<Vector, String> {
    for (key in vecKeys) {
      if (fields.exists(key)) return readRawVec3(fields, [key], new Vector(0.0, 0.0, 0.0), owner);
    }
    final spacingOpt = readOptionalLength(fields, spacingKeys);
    var hasDir = false;
    for (key in dirKeys) if (fields.exists(key)) hasDir = true;
    if (spacingOpt != null || hasDir) {
      final spacing = spacingOpt ?? {
        return Err('$owner requires spacing alongside direction');
      };
      if (!Math.isFinite(spacing)) return Err('$owner spacing must be finite');
      final dir = try readVector(fields, dirKeys, Vector.X(), owner);
      return Ok(dir.scale(spacing));
    }
    if (scalarKeys.length == 3 && (fields.exists(scalarKeys[0]) || fields.exists(scalarKeys[1])
      || fields.exists(scalarKeys[2]))) {
      return Ok(new Vector(readLength(fields, [scalarKeys[0]], 0.0),
        readLength(fields, [scalarKeys[1]], 0.0),
        readLength(fields, [scalarKeys[2]], 0.0)));
    }
    if (!required) return Ok(new Vector(0.0, 0.0, 0.0));
    return Err('$owner requires step vector, dx/dy/dz, or direction + spacing');
  }

  static function readOptionalAngleDeg(fields:Map<String, Value>, keys:Array<String>, fallbackDeg:Float,
      owner:String):Result<Float, String> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      return switch v {
        case Number(n, dim) if (dim == ""): Ok(n);
        case Number(n, dim) if (dim == "angle"): Ok(n * (180.0 / Math.PI));
        default: Err('$owner must be an angle or degree number');
      };
    }
    return Ok(fallbackDeg);
  }
}
