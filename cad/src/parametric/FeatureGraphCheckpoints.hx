package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.FeatureGraphLowerer.LoweredHoleFace;
import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.PartGeometry;
import materia.cad.ir.FeatureGraphLowerer.SolvedSketchProfile;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.HxonLowererValues.HxonLoweredPath3D;
import materia.cad.ir.PartFeatureSemantics.ResolvedThreadSpec;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartChamfer;
import materia.cad.parametric.DocumentHxonSchema.HxonPartConstrained;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumAxis;
import materia.cad.parametric.DocumentHxonSchema.HxonPartThread;
import materia.cad.parametric.HxonThreadAttributes.ThreadMark;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumPlane;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDraft;
import materia.cad.parametric.DocumentHxonSchema.HxonPartFillet;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHole;
import materia.cad.parametric.DocumentHxonSchema.HxonPartShell;
import materia.cad.parametric.FeatureGraph.MultiBodyShapes;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.SketchSolver;
import materia.cad.sketch.SolvedSketch;
import materia.component.Blueprint.BlueprintFeature;
import materia.spatial.LengthUnit;
import std.document.Block;
import std.expression.Context;
import std.schema.Binding;
import std.collections.ReadonlyArray;
import std.schema.HxonPath;

/** What to lower a part document for. */
typedef CheckpointOptions = {
  /** Refuse features whose faces the document may name otherwise, instead of naming what can be. */
  ?documentNames:Bool,
  /** Keep the bodies the part does not export. */
  ?allBodies:Bool,
  /**
   * The caller puts the threads on the solids it takes (`threaded`). Without this a part with threads is not lowered, as
   * its solids and graph would lack them.
   */
  ?attachesThreads:Bool,
  /** Imported solids by key, as bounds and as OCCT shapes. */
  ?importedMeshes:Map<String, FeatureGraphImportedMesh>,
  ?importedShapes:Map<String, Shape>,
  /**
   * Make the solids for the part's own document: in its length unit, and with those only the document can make, from
   * these assets and extensions.
   */
  ?document:{
    ?extensions:Array<PartHxonExtension>,
    ?assetStore:AssetStore
  }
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
  final drafts:Map<String, HxonPartDraft>;
  final datumPlanes:Map<String, HxonPartDatumPlane>;
  final datumAxes:Map<String, HxonPartDatumAxis>;
  final threads:Map<String, HxonPartThread>;
  final mmPerUnit:Float;
  /** The solids that enter the graph as inputs, by feature ID, and those converted to its unit. */
  final documentSolids:Map<String, Shape> = Map();
  final converted:Array<Shape> = [];
  var askedDocument:Bool = false;
  final lowered:Array<BlueprintFeature> = [];
  final imports:Array<FeatureGraphImportedMesh> = [];
  final runs:Array<MultiBodyShapes> = [];
  final shapes:Map<String, Shape> = Map();
  /** The face each hole was drilled into, by the ID of its feature. */
  final drilled:Map<String, LoweredHoleFace> = Map();
  var executed:Int = 0;

  function new(final binding:Binding<HxonPart>, final options:CheckpointOptions) {
    final part = binding.value;
    constrained = HxonPartGraph.featureIndex(binding, part.constrained, part.body, body -> body.constrained,
      item -> item.header);
    holes = HxonPartGraph.featureIndex(binding, part.hole, part.body, body -> body.hole, item -> item.header);
    fillets = HxonPartGraph.featureIndex(binding, part.fillet, part.body, body -> body.fillet, item -> item.header);
    chamfers = HxonPartGraph.featureIndex(binding, part.chamfer, part.body, body -> body.chamfer, item -> item.header);
    shells = HxonPartGraph.featureIndex(binding, part.shell, part.body, body -> body.shell, item -> item.header);
    drafts = HxonPartGraph.featureIndex(binding, part.draft, part.body, body -> body.draft, item -> item.header);
    datumPlanes = HxonPartGraph.featureIndex(binding, part.datumPlane, part.body, body -> body.datumPlane,
      item -> item.header);
    datumAxes = HxonPartGraph.featureIndex(binding, part.datumAxis, part.body, body -> body.datumAxis,
      item -> item.header);
    threads = HxonPartGraph.featureIndex(binding, part.thread, part.body, body -> body.thread, item -> item.header);
    mmPerUnit = LengthUnit.tryMillimetresPerUnit(part.length_unit) ?? 0.0;
  }

  public static function lower(binding:Binding<HxonPart>, ?options:CheckpointOptions):FeatureGraphCheckpoints {
    final result = FeatureGraphCheckpoints(binding, options ?? {});
    // Checkpoint solids carry no face attributes, and the document takes them as they are.
    if (options?.attachesThreads != true && HxonThreadAttributes.required(binding.value)) return result;
    if (result.mmPerUnit == 1.0 || (options?.document != null && result.mmPerUnit > 0.0)) {
      result.graph = materia.cad.ir.FeatureGraphLowerer.tryLowerParsedDocument(binding.document, null, null, null,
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
    if (mmPerUnit == 1.0) return result;
    return [for (tag => solid in result) tag => convert(solid, 1.0 / mmPerUnit)];
  }

  @:borrowed function convert(solid:Shape, factor:Float):Shape {
    final scaled = solid.scale(factor);
    converted.push(scaled);
    return scaled;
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
    try {
      final found = solve(node, plane, resolve);
      final profile = found == null ? null : FeatureGraphLowerer.profileFromSolved(found.sketch, found.solved,
        found.workplane, {
          supportId: found.data.support,
          blockId: node.id,
          arcSegments: requiresDocumentNames() ? FeatureGraphLowerer.EXACT_SEGMENTS : null
        });
      if (profile == null) return null;
      solvedSketches.set(keyOf(node), profile);
      if (node.id != null) solvedSketches.set(node.id, profile);
      return profile;
    } catch (_:Exception) {
      // The document says what is wrong with the sketch or its support.
      return null;
    }
  }

  public function solvePath(node:Block, plane:Null<LoweredPlane3D>,
      resolve:(String) -> Null<String>):Null<HxonLoweredPath3D> {
    final id = node.id;
    if (id == null) return null;
    try {
      final found = solve(node, plane, resolve);
      return found == null ? null
        : FeatureGraphLowerer.pathFromSolved(found.sketch, found.solved, found.workplane, id);
    } catch (_:Exception) {
      return null;
    }
  }

  function solve(node:Block, plane:Null<LoweredPlane3D>, resolve:(String) -> Null<String>):Null<{
    data:HxonPartConstrained,
    sketch:ConstrainedSketch,
    solved:SolvedSketch,
    workplane:Plane
  }> {
    final data = constrained.get(keyOf(node));
    if (data == null || !data.active) return null;
    final workplane = if (data.support != null) {
      attachedPlane(node, data.support, data.face_axis, data.face_name, data.face_position, resolve);
    } else if (plane != null) {
      Plane(Vector(plane.ox, plane.oy, plane.oz), Vector(plane.xx, plane.xy, plane.xz),
        Vector(plane.nx, plane.ny, plane.nz));
    } else {
      null;
    };
    if (workplane == null) return null;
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
    final sketch = HxonSketch.author(data, workplane, "mm", projections, node);
    return switch SketchSolver.trySolve(sketch, null, null, false) {
      case Ok(solved): {
        data: data,
        sketch: sketch,
        solved: solved,
        workplane: workplane
      };
      case Err(_): null;
    };
  }

  public function supportPlane(node:Block, resolve:(String) -> Null<String>):Null<LoweredPlane3D> {
    final data = datumPlanes.get(keyOf(node));
    if (data == null || data.support == null) return null;
    try {
      final plane = attachedPlane(node, data.support, data.face_axis, data.face_name, data.face_position, resolve);
      return plane == null ? null : FeatureGraphLowerer.loweredPlane(plane);
    } catch (_:Exception) {
      return null;
    }
  }

  /** The plane of the face of `support` that block `node` selects. */
  function attachedPlane(node:Block, support:String, axis:Null<Array<Float>>, name:Null<String>, position:String,
      resolve:(String) -> Null<String>):Null<Plane> {
    final supportId = resolve(support);
    if (axis == null || supportId == null) return null;
    final normal = HxonPartGraph.requireVector(axis, "face_axis");
    return faceWorkplane(supportId, HxonFaceSupport.recipe(normal, name, position,
      node.field("face_position") != null),
      FaceWorkplane.xForNormal(normal));
  }

  public function documentSolid(node:Block):Null<FeatureGraphImportedMesh> {
    final id = node.id;
    if (id == null || options.document == null) return null;
    if (!askedDocument) {
      askedDocument = true;
      evaluateDocumentSolids(options.document.extensions ?? [], options.document.assetStore);
    }
    return documentSolids.exists(id) ? FeatureGraphImportedMesh(DOCUMENT_KEY + id, [], []) : null;
  }

  public function threadCutter(id:String, spec:ResolvedThreadSpec, origin:Vec3, axis:Vec3,
      xAxis:Null<Vec3>):Null<FeatureGraphImportedMesh> {
    // A cutter's clearances are fixed numbers in the document's unit, so it is made in that.
    final unit = mmPerUnit;
    final own = ResolvedThreadSpec(spec.majorDiameter / unit, spec.minorDiameter / unit, spec.pitch / unit,
      spec.length / unit, spec.turns, spec.internal, spec.leftHanded, spec.cosmetic, spec.startAngleDeg,
      spec.segmentsPerTurn, spec.starts, spec.leadInChamfer / unit);
    final ownOrigin = {x: origin.x / unit, y: origin.y / unit, z: origin.z / unit};
    try {
      if (FeatureGraphProgram.buildThreadToolProgram(own, ownOrigin, axis, xAxis) is Ok(program)) {
        final key = id + "-tool";
        documentSolids.set(key, inMillimetres(FeatureGraph.executeShape(program)));
        return FeatureGraphImportedMesh(DOCUMENT_KEY + key, [], []);
      }
    } catch (_:Exception) {
      // The document says what is wrong with the thread.
    }
    return null;
  }

  /** `solid`, which is in the document's unit, in mm. Takes it over. */
  function inMillimetres(solid:Shape):Shape {
    if (mmPerUnit == 1.0) return solid;
    defer solid.close();
    return solid.scale(mmPerUnit);
  }

  /** Have the document make every solid no operation makes, each chain of them once, from its last block. */
  function evaluateDocumentSolids(extensions:Array<PartHxonExtension>, assetStore:Null<AssetStore>):Void {
    final ids:Array<String> = [];
    function visit(block:Block):Void {
      final id = block.id;
      if (id != null && (block.kind == "import" || extensions.any(item -> item.blockKinds().contains(block.kind))))
        ids.push(id);
      if (block.kind == "part" || block.kind == "body") {
        for (child in block.children) visit(child);
      }
    }
    visit(binding.document.roots[0]);
    ids.reverse();
    for (id in ids) {
      if (documentSolids.exists(id)) continue;
      // The document says what is wrong with a block that fails.
      if (DocumentHxonCompiler.compile(binding, null, id, extensions, assetStore) is Ok(made)) {
        defer made.document.close();
        for (madeId => entry in made.entriesByBlockId) {
          final solid = entry.solid ? entry.outputFeature.currentShape() : null;
          if (solid == null || documentSolids.exists(madeId)) continue;
          documentSolids.set(madeId, inMillimetres(solid.cloneShape()));
        }
      }
    }
  }

  public function solidBounds(id:String):Null<FeatureGraphBounds> {
    final bounds = solid(id)?.bounds();
    if (bounds == null) return null;
    final low = Vector.fromNative(bounds.get_min());
    final high = Vector.fromNative(bounds.get_max());
    return FeatureGraphBounds(low.x, low.y, low.z, high.x, high.y, high.z);
  }

  public function holeFace(node:Block, targetId:String):Null<LoweredHoleFace> {
    final data = holes.get(keyOf(node));
    if (data == null) return null;
    try {
      final axis = HxonPartGraph.requireVector(data.face_axis, "face_axis");
      final plane = faceWorkplane(targetId, HxonFaceSupport.recipe(axis, data.face_name, data.face_position,
        node.field("face_position") != null),
        DocumentHxon.holeXDirection(axis));
      final size = solidBounds(targetId);
      if (size == null) return null;
      final n = plane.normal;
      final face = LoweredHoleFace(FeatureGraphLowerer.loweredPlane(plane), Math.abs(n.x) * (size.maxX - size.minX)
        + Math.abs(n.y) * (size.maxY - size.minY) + Math.abs(n.z) * (size.maxZ - size.minZ));
      drilled.set(node.id ?? HxonPath.blockPath(node), face);
      return face;
    } catch (_:Exception) {
      return null;
    }
  }

  /**
   * A copy of `solid` with the threads of those of `features`, the ones that make it, that are tapped holes or cosmetic
   * threads: what `DocumentHxon` puts on its faces. Fails where only the document can tell what becomes of a thread.
   */
  public function threaded(solid:Shape, features:ReadonlyArray<BlueprintFeature>):Result<Shape, String> {
    var result = solid.cloneShape();
    var committed = false;
    defer {
      if (!committed) result.close();
    }
    // Blocks by the ID of the feature they lower to: their own, or their path without one.
    final blocks = Map<String, Block>();
    final root = binding.document.roots[0];
    for (child in root.children) {
      for (block in child.kind == "body" ? child.children : [child]) {
        final id = block.id ?? HxonPath.blockPath(block);
        if (blocks.exists(id)) return Err('Two blocks are "$id"');
        blocks.set(id, block);
      }
    }
    // The features whose solids have a thread on them.
    final carriers = Map<String, Bool>();
    for (feature in features) {
      final carries = LoweredFeatureGraph.inputsOf(feature).exists(id -> carriers.exists(id));
      // The threads of moved copies are where only the history of the copy tells.
      if (carries && (feature.kind == "linear_pattern" || feature.kind == "circular_pattern"
        || feature.kind == "mirror")) {
        return Err('"${feature.id}" copies a thread');
      }
      final block = blocks.get(feature.id);
      final marks = block == null ? [] : try marksOf(block, feature);
      if (carries || marks.length > 0) carriers.set(feature.id, true);
      for (mark in marks) {
        final next = HxonThreadAttributes.markCylinders(result, mark.spec, mark.placement);
        if (next == null) return Err('thread ${mark.spec.designation} of "${feature.id}" has no face of its size');
        result.close();
        result = next;
      }
    }
    committed = true;
    return Ok(result);
  }

  /** The threads that block `node`, lowered to `feature`, puts on faces. */
  function marksOf(node:Block, feature:BlueprintFeature):Result<Array<ThreadMark>, String> {
    final key = keyOf(node);
    final hole = holes.get(key);
    if (hole != null && hole.active && HxonThreadAttributes.tapped(hole)) {
      final face = drilled.get(feature.id);
      if (face == null) return Err('No drilled face for "${feature.id}"');
      return HxonThreadAttributes.holeMarks(hole, face);
    }
    final data = threads.get(key);
    if (data == null || !data.active || !data.cosmetic) return Ok([]);
    try {
      final thread = HxonThreadAttributes.blockThread(data, node.field("side") != null, mmPerUnit);
      final owner = 'thread "${HxonPartGraph.labelOf(data.header)}"';
      final datum = data.datum_axis;
      var origin = Vector(data.origin_x.value, data.origin_y.value, data.origin_z.value);
      var direction:Vector;
      if (datum == null) {
        direction = HxonPartGraph.requireVector(data.axis, '$owner axis');
      } else {
        final block = binding.document.byId(datum);
        final axis = block == null ? null : datumAxes.get(keyOf(block));
        final resolved = axis == null || !axis.active ? null : HxonPartGraph.resolveDatumAxis(axis, mmPerUnit);
        if (resolved == null) return Err('Datum axis "$datum" is inactive or unresolved in $owner datum_axis');
        origin = resolved.origin;
        direction = resolved.direction;
      }
      return Ok([{
        spec: thread.mark,
        placement: {
          origin: origin,
          axis: direction,
          length: thread.spec.length,
          majorDiameter: thread.spec.majorDiameter,
          minorDiameter: thread.spec.minorDiameter
        }
      }]);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  function keyOf(node:Block):String return binding.key(node) ?? HxonPath.blockPath(node);

  @:borrowed function solid(id:String):Null<Shape> {
    return switch shape(id) {
      case Ok(found): found;
      case Err(_): null;
    };
  }

  public function pickedElements(node:Block, sourceId:String):Null<Array<Int>> {
    final path = keyOf(node);
    final source = solid(sourceId);
    if (source == null) return null;
    try {
      final shell = shells.get(path);
      if (shell != null) {
        // The document has no selection by feature or by a turned frame.
        return shell.feature != null || shell.x_axis != null ? null
          : DocumentHxonFinishEval.shellSelection(shell).indices(source);
      }
      final draft = drafts.get(path);
      if (draft != null) return DocumentHxonFinishEval.draftSelection(draft).indices(source);
      final fillet = fillets.get(path);
      final chamfer = chamfers.get(path);
      if (fillet == null && chamfer == null) return null;
      final recipe = if (fillet != null) DocumentHxonFinishEval.filletSelection(fillet) else if (chamfer != null)
        DocumentHxonFinishEval.chamferSelection(chamfer) else null;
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
  static inline final DOCUMENT_KEY = "document:";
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
    for (id => solid in documentSolids) inputs.set(DOCUMENT_KEY + id, solid);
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
    for (solid in documentSolids) solid.close();
    documentSolids.clear();
    for (solid in converted) solid.close();
    converted.truncate(0);
  }

  public function dispose():Void close();
}
