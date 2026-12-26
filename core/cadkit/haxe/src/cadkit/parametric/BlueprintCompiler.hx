package cadkit.parametric;

import cadkit.ElementNames;
import cadkit.Shape;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.PlaceFeature;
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

/**
 * Compiles pure-data ADR-006 `Blueprint`s (`HxonPart`, `FeatureGraph`, `PinnedAsset`, or
 * recursive `SubAssembly`) into CadKit B-rep solids (`Part`) and resolves all `BlueprintPort`s
 * (`DatumFrame` and `TopologyAnchor`) into concrete 3D frames.
 */
class BlueprintCompiler {
  /** Compile a single-part `Blueprint` into a CadKit `Part` and concrete 3D port frames. */
  public static function compile(blueprint:Blueprint,
      ?assetResolver:String->Result<String, String>):Result<CompiledBlueprint, String> {
    return compileInternal(blueprint, null, assetResolver, 16, []);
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
    }

    try {
      switch blueprint.body {
        case HxonPart(_documentId, source, params):
          final effectiveSource = switch PartComponent.applyParams(source, params) {
            case Ok(s): s;
            case Err(e): return Err('Blueprint "${blueprint.componentId}" failed applying params: $e');
          };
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

        case FeatureGraph(features):
          final graphOut = compileFeatureGraph(blueprint.componentId, features)?;
          compiledDoc = graphOut.document;
          compiledPart = graphOut.part;
          for (id => feat in graphOut.featuresById) featuresById.set(id, feat);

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
        final resolved = switch resolvePort(bpPort, part.shape, featuresById, transformedByChild, mmPerUnit) {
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

  static function compileFeatureGraph(componentId:String,
      features:ReadonlyArray<BlueprintFeature>):Result<{
        document:Document,
        part:Part,
        featuresById:Map<String, Feature>
      }, String> {
    if (features.length == 0) return Err('FeatureGraph for "$componentId" has no features');
    final doc = new Document(null, true, "mm");
    final byId = new Map<String, Feature>();
    final unconsumed:Array<Feature> = [];
    var lastSolid:Null<Feature> = null;

    function markConsumed(feat:Feature):Void {
      unconsumed.remove(feat);
    }

    try {
      for (f in features) {
        final kind = f.kind.trim().toLowerCase();
        final fields = f.fields;
        final built:Feature = switch kind {
          case "box", "block":
            final sx = try requireLength(fields, ["x", "width"], 'feature "${f.id}"');
            final sy = try requireLength(fields, ["y", "depth"], 'feature "${f.id}"');
            final sz = try requireLength(fields, ["z", "height", "length"], 'feature "${f.id}"');
            final align = readStringList(fields, ["align"]) ?? ["centre", "centre", "min"];
            final base = doc.add(new BlockFeature(sx, sy, sz, align));
            final ox = readLength(fields, ["ox", "origin_x", "cx"], 0.0);
            final oy = readLength(fields, ["oy", "origin_y", "cy"], 0.0);
            final oz = readLength(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
            if (ox != 0.0 || oy != 0.0 || oz != 0.0) {
              doc.add(PlaceFeature.offset(base, ox, oy, oz));
            } else {
              base;
            }

          case "cylinder":
            final rOpt = readOptionalLength(fields, ["radius"]);
            final dOpt = readOptionalLength(fields, ["diameter"]);
            final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
              doc.close();
              return Err('FeatureGraph cylinder "${f.id}" requires radius or diameter');
            };
            final fromVal = readLength(fields, ["from", "zMin"], 0.0);
            final toOpt = readOptionalLength(fields, ["to"]);
            final hOpt = readOptionalLength(fields, ["height", "length"]);
            final toVal = if (toOpt != null) toOpt else if (hOpt != null) fromVal + hOpt else {
              doc.close();
              return Err('FeatureGraph cylinder "${f.id}" requires height, length, or to');
            };
            final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
            final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
            final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
            final axis = try readVector(fields, ["axis"], Vector.Z(), 'cylinder "${f.id}" axis');
            doc.add(new CylinderAlongFeature(new Vector(ox, oy, oz), axis, radius, fromVal, toVal));

          case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
            final opName = kind == "boolean" ? (readString(fields, ["operation"]) ?? "fuse") : kind;
            final op = switch opName.toLowerCase() {
              case "fuse", "add", "union": BooleanOperation.Fuse;
              case "cut", "subtract": BooleanOperation.Cut;
              case "common", "intersect": BooleanOperation.Common;
              case other:
                doc.close();
                return Err('FeatureGraph boolean "${f.id}" has unknown operation "$other"');
            };
            final firstId = readString(fields, ["first", "target"]);
            final secondId = readString(fields, ["second", "tool"]);
            final first = firstId != null ? byId.get(firstId) : lastSolid;
            if (first == null) {
              doc.close();
              return Err('FeatureGraph $kind "${f.id}" missing base feature');
            }
            final second:Null<Feature> = if (secondId != null) {
              byId.get(secondId);
            } else if (readOptionalLength(fields, ["x", "width"]) != null) {
              final sx = try requireLength(fields, ["x", "width"], 'feature "${f.id}"');
              final sy = try requireLength(fields, ["y", "depth"], 'feature "${f.id}"');
              final sz = try requireLength(fields, ["z", "height", "length"], 'feature "${f.id}"');
              final align = readStringList(fields, ["align"]) ?? ["centre", "centre", "min"];
              final toolBase = doc.add(new BlockFeature(sx, sy, sz, align));
              final ox = readLength(fields, ["ox", "origin_x", "cx"], 0.0);
              final oy = readLength(fields, ["oy", "origin_y", "cy"], 0.0);
              final oz = readLength(fields, ["oz", "origin_z", "cz", "zMin"], 0.0);
              (ox != 0.0 || oy != 0.0 || oz != 0.0) ? doc.add(PlaceFeature.offset(toolBase, ox, oy, oz)) : toolBase;
            } else {
              null;
            };
            if (second == null) {
              doc.close();
              return Err('FeatureGraph $kind "${f.id}" missing tool/second feature "$secondId"');
            }
            markConsumed(first);
            markConsumed(second);
            doc.add(new BooleanFeature(first, second, op));

          case "hole":
            final targetId = readString(fields, ["target", "first"]);
            final target = targetId != null ? byId.get(targetId) : lastSolid;
            if (target == null) {
              doc.close();
              return Err('FeatureGraph hole "${f.id}" requires a target solid');
            }
            final rOpt = readOptionalLength(fields, ["radius"]);
            final dOpt = readOptionalLength(fields, ["diameter"]);
            final radius = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
              doc.close();
              return Err('FeatureGraph hole "${f.id}" requires diameter or radius');
            };
            final ox = readLength(fields, ["x", "ox", "origin_x"], 0.0);
            final oy = readLength(fields, ["y", "oy", "origin_y"], 0.0);
            final oz = readLength(fields, ["z", "oz", "origin_z"], 0.0);
            final axis = try readVector(fields, ["axis"], Vector.Z(), 'hole "${f.id}" axis');
            final depthOpt = readOptionalLength(fields, ["depth", "length", "height"]);
            final fromVal = readLength(fields, ["from"], depthOpt == null ? -1000.0 : 0.0);
            final toVal = readLength(fields, ["to"], depthOpt ?? 1000.0);
            final tool = doc.add(new CylinderAlongFeature(new Vector(ox, oy, oz), axis, radius, fromVal, toVal));
            markConsumed(target);
            doc.add(new BooleanFeature(target, tool, BooleanOperation.Cut));

          case "place", "translate":
            final srcId = readString(fields, ["source", "target"]);
            final src = srcId != null ? byId.get(srcId) : lastSolid;
            if (src == null) {
              doc.close();
              return Err('FeatureGraph place "${f.id}" missing source feature');
            }
            final ox = readLength(fields, ["x", "ox", "dx"], 0.0);
            final oy = readLength(fields, ["y", "oy", "dy"], 0.0);
            final oz = readLength(fields, ["z", "oz", "dz"], 0.0);
            markConsumed(src);
            doc.add(PlaceFeature.offset(src, ox, oy, oz));

          default:
            doc.close();
            return Err('FeatureGraph "${componentId}" has unsupported feature kind "${f.kind}"');
        };

        if (f.id != "") {
          doc.nameFeature(built, "bp-" + f.id);
          byId.set(f.id, built);
        }
        unconsumed.push(built);
        lastSolid = built;
      }

      if (lastSolid == null) {
        doc.close();
        return Err('FeatureGraph for "$componentId" produced no solid feature');
      }
      doc.setOutput(lastSolid);
      doc.recompute();
      final resultShape = if (unconsumed.length <= 1) {
        doc.result().cloneShape();
      } else {
        final shapes:Array<Shape> = [];
        for (u in unconsumed) {
          final s = u.currentShape();
          if (s != null) shapes.push(s.cloneShape());
        }
        final combined = Shape.compound(shapes);
        for (s in shapes) s.close();
        combined;
      };
      return Ok({document: doc, part: new Part(resultShape), featuresById: byId});
    } catch (error:Exception) {
      if (!doc.isClosed()) doc.close();
      return Err('FeatureGraph "$componentId" compile failed: ${error.message}');
    }
  }

  static function resolvePort(bpPort:BlueprintPort, partShape:Shape, featuresById:Map<String, Feature>,
      childShapesById:Map<String, Shape>, mmPerUnit:Float):Result<ResolvedPort, String> {
    return switch bpPort.anchor {
      case DatumFrame(pose):
        if (!pose.isValid()) return Err("datum pose is invalid");
        final frame = poseToFrame(pose);
        Ok(new ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata));

      case TopologyAnchor(target):
        final sourceShape = if (target.feature != "") {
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
}
