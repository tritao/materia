package materia.cad.parametric;

import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.BlueprintCompiler.ResolvedPort;
import materia.cad.parametric.BlueprintCompiler.TopologyAnchorResolution;
import materia.cad.parametric.BlueprintCompiler.TopologyAnchorStatus;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;
import materia.cad.threads.Threads;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.component.Blueprint.TopologySelector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * `BlueprintPort` and `TopologyAnchor` resolution: selector parsing, persistent names with their geometric hints
 * (plans/TOPOLOGICAL_NAMING.md, TN-D9), and the selector text `captureTopologySelector` stores.
 */
internal class BlueprintAnchorResolver {
  internal static function isGeometricOrIndexSelector(selector:String):Bool {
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

  internal static function hasElementNamePort(ports:ReadonlyArray<BlueprintPort>):Bool {
    for (p in ports) {
      if (p.anchor is TopologyAnchor(target)) {
        final s = target.selector.trim();
        if (s != "" && !isGeometricOrIndexSelector(s)) return true;
      }
    }
    return false;
  }

  internal static function resolvePort(bpPort:BlueprintPort, partShape:Shape, featuresById:Map<String, Feature>,
      exportedFeatureShapes:Map<String, Shape>, finalFeatureIds:Map<String, Bool>,
      childShapesById:Map<String, Shape>, mmPerUnit:Float):Result<ResolvedPort, String> {
    return switch bpPort.anchor {
      case DatumFrame(pose):
        if (!pose.isValid()) return Err("datum pose is invalid");
        final frame = BlueprintCompiler.poseToFrame(pose);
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
        final pose = BlueprintCompiler.frameToPose(frame);
        if (!pose.isValid()) return Err("resolved topology frame is invalid");
        Ok(ResolvedPort(bpPort.name, bpPort.kind, pose, frame, bpPort.metadata, anchor.status));
    };
  }

  /**
    The frame of a face port on `shape`: `face:<selector>` is the selected face's connector frame, and `face-min:<name>` /
    `face-max:<name>` the point of a named round face's axis at its lower or upper end. The axis of a round face points up
    (+Z, else +Y, else +X) so that offsets along it do not depend on how the kernel drew the face.
   */
  internal static function resolveFacePort(shape:Shape, portName:String):Result<BlueprintPose, String> {
    final split = portName.splitOnce(":");
    if (split == null || split.after.trim() == "") return Err('face port "$portName" names no face');
    final selector = split.after.trim();
    return try {
      if (split.before == "face") {
        final anchor = resolveTopologyAnchor(shape, TopologySelector("", Face, selector));
        final frame = anchor.frame;
        if (frame == null) return Err(anchor.problem);
        final pose = BlueprintCompiler.frameToPose(frame);
        final z = Vector(pose.zx, pose.zy, pose.zz);
        Ok(axisPose(Vector(pose.ox, pose.oy, pose.oz), isRound(shape, selector) ? upward(z) : z));
      } else {
        final name = stripPrefix(selector, "name:") ?? selector;
        if (!ElementNames.isStrong(name)) return Err('face name "$name" is not a persistent name');
        final indices = Threads.namedIndices(shape, name);
        if (indices.length != 1) return Err('${indices.length} faces are named "$name"');
        final face = shape.subshape(CadKit.ShapeKind.Face, indices[0]);
        defer face.close();
        final extent = Threads.extent(face);
        final axis = face.faceAxis();
        final origin = Vector.fromNative(axis.get_origin());
        final direction = Vector.fromNative(axis.get_direction()).normalized();
        final up = upward(direction);
        final atHigh = split.before == "face-max";
        final along = (up.dot(direction) > 0) == atHigh ? extent.maximum : extent.minimum;
        Ok(axisPose(origin.add(direction.scale(along)), up));
      }
    } catch (error:Exception) {
      Err('face port "$portName": ${error.message}');
    };
  }

  /** Whether a face selector picks a face with an axis of no particular sense. */
  static function isRound(shape:Shape, selector:String):Bool {
    final name = (stripPrefix(selector, "name:") ?? selector).split(";")[0];
    if (!ElementNames.isStrong(name)) return selector.toLowerCase().startsWith("cylinder");
    final indices = Threads.namedIndices(shape, name);
    if (indices.length != 1) return false;
    final face = shape.subshape(CadKit.ShapeKind.Face, indices[0]);
    defer face.close();
    return isAxialSurface(face.surfaceKind());
  }

  static function upward(axis:Vector):Vector {
    var leading = axis.x;
    if (Math.abs(axis.z) > 1e-6) leading = axis.z;
    else if (Math.abs(axis.y) > 1e-6) leading = axis.y;
    return leading > 0 ? axis : axis.scale(-1.0);
  }

  static function axisPose(at:Vector, z:Vector):BlueprintPose {
    final seed = Math.abs(z.x) < 0.9 ? Vector(1, 0, 0) : Vector(0, 1, 0);
    final x = seed.subtract(z.scale(seed.dot(z))).normalized();
    final y = z.cross(x);
    return BlueprintPose(at.x, at.y, at.z, x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z);
  }

  /**
    Resolve a `TopologySelector` against `shape`. Geometric, intent and index selectors select by geometry. Any other
    selector is a persistent element name, `name:` prefix optional, and follows TN-D9: the exact name, then an alias,
    then a structural relative, with the hints `captureTopologySelector` stored after the name separating what the name
    alone cannot. What stays tied is `Ambiguous`, never guessed.
   */
  internal static function resolveTopologyAnchor(shape:Shape, target:TopologySelector):TopologyAnchorResolution {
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

    Because `compilePart` executes lowerable `.part.hxon` documents through ONE checkpointed `FeatureGraph` engine,
    every element already carries its persistent name on `shape` with zero recompilation.
   */
  internal static function captureTopologySelector(blueprint:Blueprint, shape:Shape, kind:TopologyKind, index:Int,
      hasIndexPorts:Bool, ?_assetStore:AssetStore):String {
    final byIndex = 'index:$index';
    final element = elementKind(kind);
    if (index < 0 || index >= shape.subshapeCount(element)) return byIndex;
    final partSource = switch blueprint.body {
      case Part(source): source;
      case SubAssembly(_): return nameSelector(shape, kind, index) ?? byIndex;
    };
    if (partSource is Features(_)) return nameSelector(shape, kind, index) ?? byIndex;
    if (hasIndexPorts && !hasElementNamePort(blueprint.ports)) return byIndex;
    return hxonNameSelector(shape, kind, index) ?? byIndex;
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
