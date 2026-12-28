package cadkit.parametric;

import cadkit.Shape;
import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphLowerer.LoweredHoleFace;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.PartGeometry;
import cadkit.ir.FeatureGraphLowerer.SolvedSketchProfile;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartChamfer;
import cadkit.parametric.DocumentHxonSchema.HxonPartConstrained;
import cadkit.parametric.DocumentHxonSchema.HxonPartFillet;
import cadkit.parametric.DocumentHxonSchema.HxonPartHole;
import cadkit.parametric.DocumentHxonSchema.HxonPartShell;
import cadkit.parametric.FeatureGraph.MultiBodyShapes;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.SketchSolver;
import componentkit.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Context;
import std.schema.Binding;
import std.schema.HxonPath;

/** What to lower a part document for. */
typedef CheckpointOptions = {
  /** Refuse features whose faces the document may name otherwise, instead of naming what can be. */
  ?documentNames:Bool,
  /** Keep the bodies the part does not export. */
  ?allBodies:Bool,
  /** Imported solids by key, as bounds and as OCCT shapes. */
  ?importedMeshes:Map<String, FeatureGraphImportedMesh>,
  ?importedShapes:Map<String, Shape>
}

/**
 * A part document lowered to `FeatureGraph` IR, with the solid each feature leaves. Features run on OCCT once each, in
 * as few native calls as the document allows: a sketch on a face or a hole in one needs the solids before it, so the
 * features up to there run first and the rest continue from those checkpoints.
 *
 * Its face and edge names are the ones `DocumentHxon` gives, for all features with `documentNames`. This owns the shapes.
 */
class FeatureGraphCheckpoints implements PartGeometry implements std.Disposable {
  /** The lowered part, or null when some feature needs the full document; `shape` then has the features before it. */
  public private(set) var graph:Null<LoweredFeatureGraph> = null;
  /** The face-attached and constrained sketches solved on the way, by block ID and path. */
  public final solvedSketches:Map<String, SolvedSketchProfile> = Map();
  final constrained:Map<String, HxonPartConstrained>;
  final holes:Map<String, HxonPartHole>;
  final fillets:Map<String, HxonPartFillet>;
  final chamfers:Map<String, HxonPartChamfer>;
  final shells:Map<String, HxonPartShell>;
  final lowered:Array<BlueprintFeature> = [];
  final imports:Array<FeatureGraphImportedMesh> = [];
  final runs:Array<MultiBodyShapes> = [];
  final shapes:Map<String, Shape> = Map();
  var executed:Int = 0;

  function new(final binding:Binding<HxonPart>, final options:CheckpointOptions) {
    final part = binding.value;
    constrained = HxonPartGraph.featureIndex(part.constrained, part.body, body -> body.constrained,
      item -> item.header);
    holes = HxonPartGraph.featureIndex(part.hole, part.body, body -> body.hole, item -> item.header);
    fillets = HxonPartGraph.featureIndex(part.fillet, part.body, body -> body.fillet, item -> item.header);
    chamfers = HxonPartGraph.featureIndex(part.chamfer, part.body, body -> body.chamfer, item -> item.header);
    shells = HxonPartGraph.featureIndex(part.shell, part.body, body -> body.shell, item -> item.header);
  }

  public static function lower(binding:Binding<HxonPart>, ?options:CheckpointOptions):FeatureGraphCheckpoints {
    final result = FeatureGraphCheckpoints(binding, options ?? {});
    if (binding.value.length_unit == "mm") {
      result.graph = cadkit.ir.FeatureGraphLowerer.tryLowerParsedDocument(binding.document, null, null, null,
        options?.importedMeshes, options?.allBodies ?? false, result);
    }
    return result;
  }

  /** Whether no solved sketch has an arc or circle. */
  public function hasStraightSketches():Bool {
    for (solved in solvedSketches) {
      if (!(solved.profile.names?.isStraight() ?? false)) return false;
    }
    return true;
  }

  /** IDs of the features lowered so far, in order, with those of the tools they use. */
  public function featureIds():Array<String> return [for (feature in lowered) feature.id];

  /** The solid feature `id` leaves, running the features lowered so far that have not run yet. */
  @:borrowed public function shape(id:String):Result<Shape, String> {
    _ = try run();
    final found = shapes.get(id);
    return found == null ? Err('No feature "$id" has been lowered') : Ok(found);
  }

  /**
   * Run every feature, and check that each hole and extrusion changed its solid: the kernel takes a tool that misses.
   */
  public function finish():Result<Bool, String> {
    _ = try run();
    final overlapping = requiresDocumentNames() ? lowered.find(overlaps) : null;
    if (overlapping != null) return Err('The copies of "${overlapping.id}" overlap');
    for (feature in lowered) {
      final block = binding.document.byId(feature.id);
      if (block == null || (block.kind != "hole" && block.kind != "extrude")) continue;
      final targetId = switch feature.fields.get("first") {
        case Text(id): id;
        default: continue;
      };
      final before = try shape(targetId);
      final after = try shape(feature.id);
      if (after.subshapeCount(CadKit.ShapeKind.Solid) == 0) return Err('"${feature.id}" removes the entire solid');
      if (feature.kind == "common") continue;
      final change = after.volume() - before.volume();
      if (!((feature.kind == "cut" ? -change : change) > LEAST_CHANGE * before.volume()))
        return Err('"${feature.id}" misses its solid');
      if (feature.kind != "cut"
        && after.subshapeCount(CadKit.ShapeKind.Solid) > before.subshapeCount(CadKit.ShapeKind.Solid)) {
        return Err('"${feature.id}" does not join its solid');
      }
    }
    return Ok(true);
  }

  /**
   * Run what was lowered and return the solids by the tag of the document feature they belong to. They stop at the
   * first feature that did not lower or run, or that the document would evaluate otherwise.
   */
  @:borrowed public function documentShapes():Map<String, Shape> {
    _ = run().isOk();
    final result = Map<String, Shape>();
    for (feature in lowered) {
      final solid = shapes.get(feature.id);
      if (solid == null || overlaps(feature)) break;
      result.set(TAG_PREFIX + feature.id, solid);
    }
    return result;
  }

  /** Whether the copies of a pattern run into each other: they are fused here, but stay separate in the document. */
  function overlaps(feature:BlueprintFeature):Bool {
    if (feature.kind != "linear_pattern" && feature.kind != "circular_pattern") return false;
    final source = switch feature.fields.get("source") {
      case Text(id): shapes.get(id);
      default: null;
    };
    final count = switch feature.fields.get("count") {
      case Number(value, _): Math.round(value);
      default: 0;
    };
    final result = shapes.get(feature.id);
    if (source == null || result == null) return true;
    final whole = count * source.volume();
    return result.subshapeCount(CadKit.ShapeKind.Solid) != count * source.subshapeCount(CadKit.ShapeKind.Solid)
      || Math.abs(result.volume() - whole) > 1e-9 * whole;
  }

  public function features():Array<BlueprintFeature> return lowered;

  public function importedMeshes():Array<FeatureGraphImportedMesh> return imports;

  public function expressionContext():Context return binding.context;

  public function requiresDocumentNames():Bool return options.documentNames ?? false;

  public function solveSketch(node:Block, plane:Null<LoweredPlane3D>,
      resolve:(String) -> Null<String>):Null<SolvedSketchProfile> {
    final path = HxonPath.blockPath(node);
    final data = constrained.get(path);
    if (data == null || !data.active || data.open_path) return null;
    try {
      final workplane = if (data.support != null) {
        final axis = data.face_axis;
        final supportId = resolve(data.support);
        if (axis == null || supportId == null) return null;
        final normal = HxonPartGraph.requireVector(axis, "face_axis");
        faceWorkplane(supportId, HxonFaceSupport.recipe(normal, data.face_name, data.face_position,
          node.field("face_position") != null),
          FaceWorkplane.xForNormal(normal));
      } else if (plane != null) {
        Plane(Vector(plane.ox, plane.oy, plane.oz), Vector(plane.xx, plane.xy, plane.xz),
          Vector(plane.nx, plane.ny, plane.nz));
      } else {
        return null;
      };
      final projections:Array<HxonSketch.SketchProjection> = [];
      for (edge in data.projectEdge) {
        final key = edge.header.id;
        final sourceId = resolve(edge.source);
        final recipe = HxonSketch.projectionRecipe(edge);
        final source = sourceId == null ? null : solid(sourceId);
        if (key == null || source == null) return null;
        projections.push({
          key: key,
          shape: source,
          recipe: recipe
        });
      }
      final sketch = HxonSketch.author(data, workplane, "mm", projections);
      final solved = switch SketchSolver.trySolve(sketch, null, null, false) {
        case Ok(found): found;
        case Err(_): return null;
      };
      final profile = FeatureGraphLowerer.profileFromSolved(sketch, solved, workplane, {
        supportId: data.support,
        blockId: node.id
      });
      if (profile == null) return null;
      solvedSketches.set(path, profile);
      if (node.id != null) solvedSketches.set(node.id, profile);
      return profile;
    } catch (_:Exception) {
      // The document says what is wrong with the sketch or its support.
      return null;
    }
  }

  public function holeFace(node:Block, targetId:String):Null<LoweredHoleFace> {
    final data = holes.get(HxonPath.blockPath(node));
    if (data == null) return null;
    try {
      final axis = HxonPartGraph.requireVector(data.face_axis, "face_axis");
      final plane = faceWorkplane(targetId, HxonFaceSupport.recipe(axis, data.face_name, data.face_position,
        node.field("face_position") != null),
        DocumentHxon.holeXDirection(axis));
      final bounds = solid(targetId)?.bounds();
      if (bounds == null) return null;
      final size = Vector.fromNative(bounds.get_max()).subtract(Vector.fromNative(bounds.get_min()));
      final n = plane.normal;
      return LoweredHoleFace(FeatureGraphLowerer.loweredPlane(plane),
        Math.abs(n.x) * size.x + Math.abs(n.y) * size.y + Math.abs(n.z) * size.z);
    } catch (_:Exception) {
      return null;
    }
  }

  @:borrowed function solid(id:String):Null<Shape> {
    return switch shape(id) {
      case Ok(found): found;
      case Err(_): null;
    };
  }

  public function pickedElements(node:Block, sourceId:String):Null<Array<Int>> {
    final path = HxonPath.blockPath(node);
    final source = solid(sourceId);
    if (source == null) return null;
    try {
      final shell = shells.get(path);
      if (shell != null) {
        // The document has no selection by feature or by a turned frame.
        return shell.feature != null || shell.x_axis != null ? null
          : DocumentHxonCompiler.shellSelection(shell).indices(source);
      }
      final fillet = fillets.get(path);
      final chamfer = chamfers.get(path);
      if (fillet == null && chamfer == null) return null;
      final recipe = if (fillet != null) DocumentHxonCompiler.filletSelection(fillet) else if (chamfer != null)
        DocumentHxonCompiler.chamferSelection(chamfer) else null;
      return recipe == null ? [] : recipe.indices(source);
    } catch (_:Exception) {
      return null;
    }
  }

  function faceWorkplane(featureId:String, selection:SelectionRecipe, xDirection:Vector):Plane {
    final support = solid(featureId) ?? throw ParametricError('No solid for "$featureId"');
    return FaceWorkplane.resolveOn(support, selection, xDirection, 0, false, tag -> {
      tag.startsWith(TAG_PREFIX) ? shapes.get(tag.replace(TAG_PREFIX, "")) : null;
    });
  }

  static inline final TAG_PREFIX = "hxon-";
  /** The part of a solid's volume an operation has to add or remove; less is rounding of a tool that only touches it. */
  internal static inline final LEAST_CHANGE = 1e-9;

  function run():Result<Bool, String> {
    if (executed == lowered.length) return Ok(true);
    final pending = lowered.slice(executed);
    final made = Map<String, Bool>();
    for (feature in pending) made.set(feature.id, true);
    // What the pending features use of the earlier ones comes in as finished shapes.
    final resumed:Array<BlueprintFeature> = [];
    final meshes = imports.copy();
    final inputs = Map<String, Shape>();
    final given = options.importedShapes;
    if (given != null) {
      for (key => shape in given) inputs.set(key, shape);
    }
    for (feature in pending) {
      for (id in LoweredFeatureGraph.inputsOf(feature)) {
        final known = shapes.get(id);
        if (made.exists(id) || known == null) continue;
        made.set(id, true);
        final key = "checkpoint:" + id;
        resumed.push(BlueprintFeature(id, "import_mesh", [
          "meshIndex" => Number(meshes.length, ""),
          "keep_names" => Boolean(true)
        ]));
        meshes.push(FeatureGraphImportedMesh(key, [], []));
        inputs.set(key, known);
      }
    }
    final program = try FeatureGraphProgram.fromFeatures(resumed.concat(pending), 0, TAG_PREFIX, null, "HxonPart",
      meshes);
    final result = try FeatureGraph.executeCheckpointed(program, "HxonPart", inputs);
    runs.push(result);
    for (feature in pending) {
      final solid = result.feature(feature.id);
      if (solid != null) shapes.set(feature.id, solid);
    }
    executed = lowered.length;
    return Ok(true);
  }

  public function close():Void {
    shapes.clear();
    for (result in runs) result.close();
    runs.truncate(0);
  }

  public function dispose():Void close();
}
