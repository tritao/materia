package app;

import CadKit;
import app.RecipeProject.RecipeProjection;
import app.editor.ViewportFraming;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Placement;
import cadkit.parametric.TopologyResolver;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.PosedParts.PartBox;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedAssemblyEdit.LinkedAssemblyProposal;
import machinekit.authoring.OuterFaces;
import machinekit.authoring.RecipeDocument;
import nativekit.scene.GeometryData;
import nativekit.scene.Transform;
import projectkit.authoring.ProjectModel.ProjectLink;
import spatialkit.Quat;
import spatialkit.Vec3;
import std.bytes.Bytes;

private typedef PendingFace = {parent:String, sign:Int, gap:Float}

private typedef FoundCylinder = {pick:CylinderPick, label:String}

/** Unpublished occurrence. Only detached geometry measurements survive preview generation. */
class PartInsertion implements std.Observable {
  final view:RecipeProjection;
  final proposal:LinkedAssemblyProposal;
  final parts:Map<String, String>;
  final previewSource:RecipeDocument;
  final supports:Map<Int, Null<Float>> = [];
  /** Roll, pitch and yaw at which `supports` were measured. */
  var supportAngles:Array<Float> = [0.0, 0.0, 0.0];
  public private(set) var mates:Array<Null<PendingFace>> = [null, null, null];
  final box:Array<Array<Float>>;
  /** Detached display mesh of the new part, in scene metres about its authored origin. */
  public final geometry:GeometryData;
  /** Detached exact solid in millimetres about its authored origin, or why there is none. */
  final solid:std.Result<Bytes, String>;
  public final label:String;
  public final id:String;
  /** World x, y, z in millimetres and yaw in degrees. */
  public private(set) var pose:Array<Float> = [0.0, 0.0, 0.0, 0.0];
  public private(set) var roll:Float = 0.0;
  public private(set) var pitch:Float = 0.0;
  /** Roll, pitch and yaw to author under a pending concentric mate. The solver turns the part from these. */
  var authoredAngles:Array<Float> = [0.0, 0.0, 0.0];
  /** World displacement per millimetre of the concentric mate's independent coordinate. */
  var travel:Null<Array<Float>> = null;
  public final cylinders:Array<FoundCylinder>;
  /** Parent cylinder of the pending concentric mate. */
  public private(set) var concentric:Null<CylinderPick> = null;
  var concentricChild:Null<CylinderPick> = null;
  /** The solved concentric mate. It holds the authoritative twist, offset and insertion choices until commit. */
  public private(set) var pendingMate:Null<CoaxialMate> = null;

  function new(view:RecipeProjection, proposal:LinkedAssemblyProposal, label:String, parts:Map<String, String>,
      box:Array<Array<Float>>, geometry:GeometryData, source:RecipeDocument, found:Array<FoundCylinder>,
      solid:std.Result<Bytes, String>) {
    this.solid = solid;
    this.geometry = geometry;
    previewSource = source;
    this.view = view;
    this.proposal = proposal;
    this.label = label;
    this.parts = parts;
    this.box = box;
    id = proposal.id;
    cylinders = found;
  }

  public static function begin(session:ProjectDocumentSession, project:RecipeProject,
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
      final low = bounds.get_min(), high = bounds.get_max();
      final box = [for (i in 0...8)[
        (i & 1) == 0 ? low.get_x() : high.get_x(),
        (i & 2) == 0 ? low.get_y() : high.get_y(),
        (i & 4) == 0 ? low.get_z() : high.get_z()
      ]];
      final geometry = CadSceneGeometry.fromMesh(shape.tessellate(0.08, 0.4), shape, [0.0, 0.0, 0.0]);
      return Ok(new PartInsertion(view, proposal, link.label, item.parts, box, geometry, source,
        findCylinders(preview, proposal.id), detach(shape)));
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
    function round(value:Float):Float return Math.round(value * 1000) / 1000;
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

  public function live(session:ProjectDocumentSession):Bool
    return session.insertion == this && session.mechanical?.current == view && !view.isClosed()
      && session.canSaveRecipeAssembly();

  public function key():String return label + ":" + pose.join(",") + ":" + roll + "," + pitch + ":"
    + [for (mate in mates) mate != null].join(",") + ":" + concentric?.member + ":" + concentric?.name + ":"
    + concentricChild?.name + ":" + pendingMate?.twist + "," + pendingMate?.offset + ","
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
      for (i => name in ["roll", "pitch", "yaw"]) source = switch source.setPlacement(id, name, angles[i]) {
        case Ok(value): value;
        case Err(reason): throw new Exception(reason);
      };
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
    final parent = concentric;
    if (parent != null && (axis == 3 || PlacementGizmo.axes[axis] != parent.axis || pendingMate?.offset != null))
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
    final mated = try authored(previewSource, fixed, moving, null);
    return solve(mated, fixed, moving);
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

  /**
   * Rebuild the draft document at the current pose, apply one validated change and solve it. Ok(false) means nothing
   * changed. A failure leaves the draft unchanged.
   */
  function editMate(change:(RecipeDocument,
    CoaxialMate) -> std.Result<RecipeDocument, String>):std.Result<Bool, String> {
    final fixed = concentric, moving = concentricChild, options = pendingMate;
    if (view.isClosed() || fixed == null || moving == null || options == null)
      return Err("No pending concentric mate");
    final draft = try authored(previewSource, fixed, moving, options);
    final next = try change(draft, mateOf(draft));
    return next == draft ? Ok(false) : solve(next, fixed, moving);
  }

  /** Take the position, orientation and travel of `mated`, or change nothing. */
  function solve(mated:RecipeDocument, fixed:CylinderPick, moving:CylinderPick):std.Result<Bool, String> {
    final original = orientation();
    try {
      final mate = mateOf(mated);
      final after = RecipeProjection.prepare(mated, null);
      defer after.dispose();
      final origin = after.placementOrigin(id);
      final angles = RecipeDocument.orientationAngles(after.placementPose(id).location.plane);
      final next = [for (i in 0...3) settle(origin[i], pose[i])];
      next.push(settleAngle(angles[2], pose[3]));
      final nextRoll = settleAngle(angles[0], roll), nextPitch = settleAngle(angles[1], pitch);
      final line = after.travelVector(id) ?? throw new Exception("Missing cylinder travel");
      authoredAngles = original;
      travel = line;
      pose = next;
      roll = nextRoll;
      pitch = nextPitch;
      concentric = fixed;
      concentricChild = moving;
      pendingMate = mate;
      return Ok(true);
    } catch (error:Exception) return Err(error.message);
  }

  function mateOf(source:RecipeDocument):CoaxialMate
    return source.coaxialMates().find(mate -> mate.child == id) ?? throw new Exception("Missing concentric mate");

  /** Only the origin matters: freeing an offset authors the current travel coordinate from it. */
  function posePlacement():Placement
    return new Placement(new Plane(new Vector(pose[0], pose[1], pose[2]), Vector.X(), Vector.Z()));

  /** The part stays where the mate put it, tilt included, as a free placement. */
  public function releaseCylinder():Void {
    concentric = null;
    concentricChild = null;
    travel = null;
    pendingMate = null;
  }

  /** World XYZ displacement per millimetre of the independent coordinate, or null without a concentric mate. */
  public function travelVector():Null<Array<Float>> return travel?.copy();

  /** Keep the current value through solver noise, and author no noise around zero. */
  static function settle(solved:Float, current:Float):Float
    return Math.abs(solved - current) < 1e-9 ? current : Math.abs(solved) < 1e-9 ? 0.0 : solved;

  static function settleAngle(solved:Float, current:Float):Float
    return settle(solved - 360 * Math.round((solved - current) / 360), current);

  /** Roll, pitch and yaw as authored: the solved ones, except while a concentric mate is pending. */
  function orientation():Array<Float> return concentric == null ? [roll, pitch, pose[3]] : authoredAngles.copy();

  function parentCylinder(parent:CylinderPick):std.Result<CylinderPick, String> {
    try {
      final shape = view.shape(parent.member);
      final index = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, parent.name).index;
      return Ok(CoaxialMate.capture(parent.member, shape, index));
    } catch (error:Exception) return Err(error.message);
  }

  public function place(axis:Int, value:Float):Void {
    if (axis < 0 || axis >= pose.length || !free(axis) || !Math.isFinite(value)) return;
    final line = travel;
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
    return ViewportFraming.poseTransform([pose[0] * scale, pose[1] * scale, pose[2] * scale], rotation().toArray());
  }

  public function corners():Array<Array<Float>> {
    final rotation = rotation();
    return [for (p in box) {
      final point = rotation.rotate(new Vec3(p[0], p[1], p[2]));
      [pose[0] + point.x, pose[1] + point.y, pose[2] + point.z];
    }];
  }

  internal function isOn(current:RecipeProjection):Bool return view == current && !view.isClosed();

  /** World millimetre box around the solid at the current pose. Throws without a solid, so a check cannot be clear. */
  internal function solidBox():PartBox {
    switch solid {
      case Err(reason): throw new Exception(reason);
      case Ok(_):
    }
    final points = corners();
    final low = points[0].copy(), high = points[0].copy();
    for (point in points) for (axis in 0...3) {
      low[axis] = Math.min(low[axis], point[axis]);
      high[axis] = Math.max(high[axis], point[axis]);
    }
    return new PartBox(low[0], low[1], low[2], high[0], high[1], high[2]);
  }

  /** The exact solid at the current pose, in world millimetres. The caller closes it. */
  internal function placedSolid():cadkit.Shape {
    final bytes = switch solid {
      case Ok(value): value;
      case Err(reason): throw new Exception(reason);
    };
    final local = cadkit.Shape.fromBytes(bytes);
    defer local.close();
    final turn = rotation();
    final x = turn.rotate(new Vec3(1, 0, 0)), z = turn.rotate(new Vec3(0, 0, 1));
    return new Location(new Plane(new Vector(pose[0], pose[1], pose[2]), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z))).apply(local);
  }

  /**
   * Face mates go first, so the concentric mate refuses any transverse axis they already drive, and an offset refuses
   * a driven travel axis. `options` carries the pending mate choices onto the new mate.
   */
  function authored(source:RecipeDocument, parent:Null<CylinderPick>, child:Null<CylinderPick>,
      options:Null<CoaxialMate>):std.Result<RecipeDocument, String> {
    var next = source;
    for (i in 0...3) if (pose[i] != 0 && mates[i] == null
      && (parent == null || PlacementGizmo.axes[i] == parent.axis))
      next = try next.setPlacement(id, PlacementGizmo.axes[i], pose[i]);
    final angles = orientation();
    for (i => name in ["roll", "pitch", "yaw"]) if (angles[i] != 0)
      next = try next.setPlacement(id, name, angles[i]);
    for (i in 0...mates.length) {
      final mate = mates[i];
      if (mate != null) next = try next.constrainFace(id, mate.parent, PlacementGizmo.axes[i], mate.sign, mate.gap);
    }
    if (parent != null && child != null) next = try next.constrainCylinders(parent, child);
    if (options != null) {
      // Every edit parses a new document, so the mate is looked up again each time.
      for (key in ["entrySide", "parentEnd", "childEnd"])
        next = try next.setInsertion(mateOf(next), key, options.insertion.value(key));
      next = try next.setTwist(mateOf(next), options.twist);
      next = try next.setOffset(mateOf(next), options.offset, posePlacement());
    }
    return Ok(next);
  }

  internal function positioned(source:RecipeDocument,
      current:Map<String, String>):std.Result<RecipeDocument, String> {
    for (key => value in parts) if (current.get(key) != value)
      return Err("Linked geometry changed. Cancel and insert again.");
    return authored(source, concentric, concentricChild, pendingMate);
  }

  public function commit(session:ProjectDocumentSession):std.Result<String, String> {
    final project = session.mechanical;
    if (project == null || !live(session)) return Err("Stale part insertion");
    _ = try SubassemblyEdit.apply(session, project, view.source, proposal, this);
    return Ok(id);
  }
}
