package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import CadKit;
import machinekit.recipe.ui.PlacementGizmo.FaceAlignment;
import machinekit.recipe.ui.PlacementGizmo.PlacementMotion;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Placement;
import cadkit.parametric.TopologyResolver;
import cadkit.scene.CadSceneGeometry;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.OuterFaces;
import machinekit.authoring.RecipeDocument;
import nativekit.scene.GeometryData;
import nativekit.scene.Transform;
import projectkit.authoring.ProjectModel.ProjectLink;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.bytes.Bytes;

private typedef PendingFace = {parent:String, sign:Int, gap:Float}

private typedef FoundCylinder = {pick:CylinderPick, label:String}

/** A validated recipe and the detached measurements from its last successful solve. */
private typedef SolvedInsertion = {
  final source:RecipeDocument;
  final mate:CoaxialMate;
  final travel:Array<Float>;
  final authoredAngles:Array<Float>;
}

private typedef PartInsertionSpec = {
  final view:RecipeProjection;
  final id:String;
  final label:String;
  final parts:Map<String, String>;
  final box:Array<Array<Float>>;
  final geometry:GeometryData;
  final source:RecipeDocument;
  final found:Array<FoundCylinder>;
  final solid:std.Result<Bytes, String>;
}

/** Unpublished occurrence. Only detached geometry measurements survive preview generation. */
class PartInsertion implements std.Observable {
  final view:RecipeProjection;
  public final id:String;
  public final label:String;
  final parts:Map<String, String>;
  final box:Array<Array<Float>>;
  final previewSource:RecipeDocument;
  final supports:Map<Int, Null<Float>> = [];
  /** Roll, pitch and yaw at which `supports` were measured. */
  var supportAngles:Array<Float> = [0.0, 0.0, 0.0];
  public private(set) var mates:Array<Null<PendingFace>> = [null, null, null];
  /** Detached display mesh of the new part, in scene metres about its authored origin. */
  public final geometry:GeometryData;
  /** Detached exact solid in millimetres about its authored origin, or why there is none. */
  final solid:std.Result<Bytes, String>;
  /** World x, y, z in millimetres and yaw in degrees. */
  public private(set) var pose:Array<Float> = [0.0, 0.0, 0.0, 0.0];
  public private(set) var roll:Float = 0.0;
  public private(set) var pitch:Float = 0.0;
  public final cylinders:Array<FoundCylinder>;
  var solved:Null<SolvedInsertion> = null;

  public var pendingMate:Null<CoaxialMate> {
    get {
      return solved?.mate;
    }
  }

  public var concentric:Null<CylinderPick> {
    get {
      final mate = pendingMate;
      return mate == null ? null : {member: mate.parent, name: mate.parentFace, axis: mate.axis};
    }
  }

  function new(spec:PartInsertionSpec) {
    view = spec.view;
    id = spec.id;
    label = spec.label;
    parts = spec.parts;
    box = spec.box;
    solid = spec.solid;
    geometry = spec.geometry;
    previewSource = spec.source;
    cylinders = spec.found;
  }

  public static function begin(session:RecipeSessionSurface, project:RecipeProject,
      link:ProjectLink):std.Result<PartInsertion, String> {
    final view = project.current;
    _ = try SubassemblyEdit.editable(session, project, view.source);
    final proposal = try LinkedAssemblyEdit.insertPart(view.source, link.label, link.id);
    final item = try SubassemblyEdit.read(session, proposal);
    final source = try LinkedAssemblyEdit.publish(view.source, proposal, item.parts);
    try {
      final preview = RecipeProjection.prepare(source, null);
      defer preview.dispose();
      final shape = preview.occurrenceInstance(proposal.id).shape();
      final bounds = shape.bounds();
      final low = bounds.get_min();
      final high = bounds.get_max();
      final box = [for (i in 0...8) [
        (i & 1) == 0 ? low.get_x() : high.get_x(),
        (i & 2) == 0 ? low.get_y() : high.get_y(),
        (i & 4) == 0 ? low.get_z() : high.get_z()
      ]];
      final geometry = CadSceneGeometry.fromMesh(shape.tessellate(0.08, 0.4), shape, [0.0, 0.0, 0.0]);
      return Ok(PartInsertion({
        view: view,
        id: proposal.id,
        label: link.label,
        parts: item.parts,
        box: box,
        geometry: geometry,
        source: source,
        found: findCylinders(preview, proposal.id),
        solid: detach(shape)
      }));
    } catch (error:Exception) return Err(error.message);
  }

  /** A failure does not stop the insertion. Interference checks then report the part as missing. */
  static function detach(shape:cadkit.Shape):std.Result<Bytes, String> {
    try {
      final plain = InterferenceCheck.plain(shape);
      defer plain.close();
      if (plain.subshapeCount(CadKit.ShapeKind.Solid) == 0) return Err("No solid geometry");
      return Ok(plain.toBytes());
    } catch (error:Exception) return Err(error.message);
  }

  /** Only the new part needs a list. The viewport picks the parent directly. */
  static function findCylinders(preview:RecipeProjection, member:String):Array<FoundCylinder> {
    final shape = preview.occurrenceInstance(member).shape();
    function round(value:Float):Float return value.roundTo(3);
    final found:Array<FoundCylinder> = [];
    for (index in 0...shape.faces().count()) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      final pick:Null<CylinderPick> = try CoaxialMate.capture(member, shape, index) catch (_:Exception) null;
      if (pick == null) continue;
      final line = face.faceAxis();
      // A trimmed cylinder's surface centroid can be off-axis. Label the axis at that height.
      final origin = Vector.fromNative(line.get_origin());
      final direction = Vector.fromNative(line.get_direction()).normalized();
      final height = Vector.fromNative(face.center()).subtract(origin).dot(direction);
      final center = origin.add(direction.scale(height));
      found.push({
        pick: pick,
        label: '${found.length + 1} · Ø${round(2 * line.get_radius())} mm · '
          + '(${round(center.x)}, ${round(center.y)}, ${round(center.z)})'
      });
    }
    return found;
  }

  public function live(session:RecipeSessionSurface):Bool
    return session.insertion == this && session.mechanical?.current == view && !view.isClosed()
      && session.canSaveRecipeAssembly();

  public function key():String return label + ":" + pose.join(",") + ":" + roll + "," + pitch + ":"
    + [for (mate in mates) mate != null].join(",") + ":" + pendingMate?.parent + ":" + pendingMate?.parentFace + ":"
    + pendingMate?.childFace + ":" + pendingMate?.twist + "," + pendingMate?.offset + ","
    + pendingMate?.insertion?.entrySide + "," + pendingMate?.insertion?.parentEnd + ","
    + pendingMate?.insertion?.childEnd;

  /** Query the real rotated solid once per axis, never on pointer motion. Positions exclude translation. */
  internal function support(axis:Int, sign:Int):Null<Float> {
    final angles = [roll, pitch, pose[3]];
    if (roll != supportAngles[0] || pitch != supportAngles[1] || pose[3] != supportAngles[2]) {
      supports.clear();
      supportAngles = angles;
    }
    final key = (axis + 1) * sign;
    if (!supports.exists(key)) {
      var source = previewSource;
      for (i => name in ["roll", "pitch", "yaw"]) {
        source = switch source.setPlacement(id, name, angles[i]) {
          case Ok(value): value;
          case Err(reason): throw Exception(reason);
        };
      }
      final preview = RecipeProjection.prepare(source, null);
      defer preview.dispose();
      final shape = preview.occurrenceInstance(id).shape();
      for (side in [-1, 1]) supports.set((axis + 1) * side, OuterFaces.support(shape, axis, side));
    }
    return supports.get(key);
  }

  /**
   * Yaw changes horizontal support planes. Release their mates before rotating. A concentric mate locks yaw and
   * leaves one independent coordinate, which carries the other two along the cylinder. An axial offset drives that too.
   */
  public function free(axis:Int):Bool {
    final parent = pendingMate;
    if (parent != null && (axis == 3 || PlacementGizmo.axes[axis] != parent.axis || parent.offset != null))
      return false;
    return axis == 3 ? mates[0] == null && mates[1] == null : mates[axis] == null;
  }

  internal function constrain(axis:Int, alignment:FaceAlignment, gap:Float):Void {
    final parent = alignment.parent;
    if (parent == null || !free(axis)) return;
    final next = mates.copy();
    next[axis] = {parent: parent, sign: alignment.sign, gap: gap};
    mates = next;
  }

  public function release(axis:Int):Void {
    final next = mates.copy();
    next[axis] = null;
    mates = next;
  }

  /**
   * Make `child`, on the new part, concentric with `parent`. The draft takes the solved position and orientation.
   * A failure leaves the draft unchanged.
   */
  public function alignCylinder(parent:CylinderPick, child:CylinderPick):std.Result<Bool, String> {
    if (view.isClosed() || parent.member == id || parent.member.contains("/") || child.member != id)
      return Err("Pick a cylinder on an existing part and one on the new part");
    final moving = cylinders.find(c -> c.pick.name == child.name)?.pick;
    if (moving == null) return Err("Pick a cylinder offered by this insertion");
    final fixed = try parentCylinder(parent);
    final draft = try placed(fixed);
    final mated = try draft.constrainCylinders(fixed, moving);
    return solve(mated);
  }

  /** Degrees about the travel axis, or null to keep the authored orientation's twist. */
  public function setTwist(value:Null<Float>):std.Result<Bool, String>
    return editMate((draft, mate) -> draft.setTwist(mate, value));

  /**
   * Millimetres between the chosen cylinder ends, or null for free travel from the current position. Refused while a
   * face mate drives the travel axis.
   */
  public function setOffset(value:Null<Float>):std.Result<Bool, String>
    return editMate((draft, mate) -> draft.setOffset(mate, value, posePlacement()));

  /** `key` is entrySide, parentEnd or childEnd. */
  public function setInsertion(key:String, value:String):std.Result<Bool, String>
    return editMate((draft, mate) -> draft.setInsertion(mate, key, value));

  /** Apply one edit to the last solved recipe. A failed edit or solve leaves the preview intact. */
  function editMate(change:(RecipeDocument,
    CoaxialMate) -> std.Result<RecipeDocument, String>):std.Result<Bool, String> {
    final current = solved;
    if (view.isClosed() || current == null) return Err("No pending concentric mate");
    final draft = try positioned(current);
    final next = try change(draft, mateOf(draft));
    return next == draft ? Ok(false) : solve(next);
  }

  /** Take the position, orientation and travel of `mated`, or change nothing. */
  function solve(mated:RecipeDocument):std.Result<Bool, String> {
    final original = orientation();
    try {
      final mate = mateOf(mated);
      final after = RecipeProjection.prepare(mated, null);
      defer after.dispose();
      final origin = after.placementOrigin(id);
      final angles = RecipeDocument.orientationAngles(after.placementPose(id).location.plane);
      final next = [for (i in 0...3) settle(origin[i], pose[i])];
      next.push(settleAngle(angles[2], pose[3]));
      final nextRoll = settleAngle(angles[0], roll);
      final nextPitch = settleAngle(angles[1], pitch);
      final line = after.travelVector(id) ?? throw Exception("Missing cylinder travel");
      solved = {source: mated, mate: mate, travel: line, authoredAngles: original};
      pose = next;
      roll = nextRoll;
      pitch = nextPitch;
      return Ok(true);
    } catch (error:Exception) return Err(error.message);
  }

  function mateOf(source:RecipeDocument):CoaxialMate
    return source.coaxialMates().find(mate -> mate.child == id) ?? throw Exception("Missing concentric mate");

  /** Only the origin matters: freeing an offset authors the current travel coordinate from it. */
  function posePlacement():Placement
    return Placement(Plane(Vector(pose[0], pose[1], pose[2]), Vector.X(), Vector.Z()));

  /** The part stays where the mate put it, tilt included, as a free placement. */
  public function releaseCylinder():Void {
    solved = null;
  }

  /** World XYZ displacement per millimetre of the independent coordinate, or null without a concentric mate. */
  public function travelVector():Null<Array<Float>> return solved?.travel?.copy();

  /** Keep the current value through solver noise, and author no noise around zero. */
  static function settle(solved:Float, current:Float):Float
    return if (Math.abs(solved - current) < 1e-9) current else if (Math.abs(solved) < 1e-9) 0.0 else solved;

  static function settleAngle(solved:Float, current:Float):Float
    return settle(solved - 360 * Math.round((solved - current) / 360), current);

  /** Roll, pitch and yaw as authored: the solved ones, except while a concentric mate is pending. */
  function orientation():Array<Float> return solved?.authoredAngles ?? [roll, pitch, pose[3]];

  function parentCylinder(parent:CylinderPick):std.Result<CylinderPick, String> {
    try {
      final shape = view.shape(parent.member);
      final index = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, parent.name).index;
      return Ok(CoaxialMate.capture(parent.member, shape, index));
    } catch (error:Exception) return Err(error.message);
  }

  public function place(axis:Int, value:Float):Void {
    if (axis < 0 || axis >= pose.length || !free(axis) || !Math.isFinite(value)) return;
    final line = solved?.travel;
    final next = pose.copy();
    if (line != null && axis < 3) {
      final slide = PlacementMotion.slide(line, value - pose[axis]);
      final point = slide.transformPoint(pose[0], pose[1], pose[2]);
      next[0] = point.x;
      next[1] = point.y;
      next[2] = point.z;
    }
    // The placed coordinate is authored, so it takes the exact value.
    next[axis] = value;
    pose = next;
  }

  function rotation():Quat {
    final radians = Math.PI / 180;
    return Quat.fromRollPitchYaw(roll * radians, pitch * radians, pose[3] * radians);
  }

  /** Scene pose of `geometry` at the draft's current position and orientation. */
  public function transform():Transform {
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    return Transform.fromRigidTransform(Transform3.from(Vec3(pose[0] * scale, pose[1] * scale, pose[2] * scale),
      rotation()));
  }

  public function corners():Array<Array<Float>> {
    final rotation = rotation();
    return [for (p in box) {
      final point = rotation.rotate(Vec3(p[0], p[1], p[2]));
      [pose[0] + point.x, pose[1] + point.y, pose[2] + point.z];
    }];
  }

  internal function isOn(current:RecipeProjection):Bool return view == current && !view.isClosed();

  /** World millimetre box around the solid at the current pose. Throws without a solid, so a check cannot be clear. */
  internal function solidBox():PartBox {
    if (solid is Err(reason)) throw Exception(reason);
    final points = corners();
    final low = points[0].copy();
    final high = points[0].copy();
    for (point in points) {
      for (axis in 0...3) {
        low[axis] = Math.min(low[axis], point[axis]);
        high[axis] = Math.max(high[axis], point[axis]);
      }
    }
    return PartBox(low[0], low[1], low[2], high[0], high[1], high[2]);
  }

  /** The exact solid at the current pose, in world millimetres. The caller closes it. */
  internal function placedSolid():cadkit.Shape {
    final bytes = switch solid {
      case Ok(value): value;
      case Err(reason): throw Exception(reason);
    };
    final local = cadkit.Shape.fromBytes(bytes);
    defer local.close();
    final turn = rotation();
    final x = turn.rotate(Vec3(1, 0, 0));
    final z = turn.rotate(Vec3(0, 0, 1));
    return Location(Plane(Vector(pose[0], pose[1], pose[2]), Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z))).apply(local);
  }

  /** Build a free placement or start a new cylinder pair. Face mates claim their axes first. */
  function placed(parent:Null<CylinderPick>):std.Result<RecipeDocument, String> {
    var next = previewSource;
    for (i in 0...3) {
      if (pose[i] != 0 && mates[i] == null
        && (parent == null || PlacementGizmo.axes[i] == parent.axis)) {
        next = try next.setPlacement(id, PlacementGizmo.axes[i], pose[i]);
      }
    }
    final angles = orientation();
    for (i => name in ["roll", "pitch", "yaw"]) {
      if (angles[i] != 0)
        next = try next.setPlacement(id, name, angles[i]);
    }
    for (i in 0...mates.length) {
      final mate = mates[i];
      if (mate != null) next = try next.constrainFace(id, mate.parent, PlacementGizmo.axes[i], mate.sign, mate.gap);
    }
    return Ok(next);
  }

  /**
   * Only the travel axis can change between cylinder solves. Fold a drag or a changed face constraint
   * into the recipe at the next discrete edit or commit. Pointer motion never prepares a projection.
   */
  function positioned(current:SolvedInsertion):std.Result<RecipeDocument, String> {
    var next = current.source;
    if (current.mate.offset != null) return Ok(next);
    final axis = current.mate.axis;
    final index = PlacementGizmo.axes.indexOf(axis);
    final face = mates[index];
    final previous = next.faceMates().find(item -> item.child == id && item.axis == axis);
    if (previous != null) {
      if (face != null && previous.parent == face.parent && previous.sign == face.sign && previous.gap == face.gap)
        return Ok(next);
      next = try next.releaseFace(previous, pose[index]);
    }
    if (face != null) return next.constrainFace(id, face.parent, axis, face.sign, face.gap);
    return next.setPlacement(id, axis, pose[index]);
  }

  public function commit(session:RecipeSessionSurface):std.Result<String, String> {
    final project = session.mechanical;
    if (project == null || !live(session)) return Err("Stale part insertion");
    final current = solved;
    final source = try (current == null ? placed(null) : positioned(current));
    _ = try SubassemblyEdit.apply(session, project, view.source, {id: id, document: source.document}, parts);
    return Ok(id);
  }
}
