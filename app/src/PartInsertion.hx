package app;

import CadKit;
import app.RecipeProject.RecipeProjection;
import cadkit.modeling.Vector;
import cadkit.parametric.TopologyResolver;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedAssemblyEdit.LinkedAssemblyProposal;
import machinekit.authoring.OuterFaces;
import machinekit.authoring.RecipeDocument;
import projectkit.authoring.ProjectModel.ProjectLink;

private typedef PendingFace = {parent:String, sign:Int, gap:Float}

private typedef FoundCylinder = {pick:CylinderPick, label:String}

/** Unpublished occurrence. Only detached geometry measurements survive preview generation. */
class PartInsertion implements std.Observable {
  final view:RecipeProjection;
  final proposal:LinkedAssemblyProposal;
  final parts:Map<String, String>;
  final previewSource:RecipeDocument;
  final supports:Map<Int, Null<Float>> = [];
  var supportYaw:Float = 0.0;
  public private(set) var mates:Array<Null<PendingFace>> = [null, null, null];
  final box:Array<Array<Float>>;
  public final label:String;
  public final id:String;
  public private(set) var pose:Array<Float> = [0.0, 0.0, 0.0, 0.0];
  public final cylinders:Array<FoundCylinder>;
  /** Parent cylinder of the pending concentric mate. */
  public private(set) var concentric:Null<CylinderPick> = null;
  var concentricChild:Null<CylinderPick> = null;

  function new(view:RecipeProjection, proposal:LinkedAssemblyProposal, label:String, parts:Map<String, String>,
      box:Array<Array<Float>>, source:RecipeDocument, found:Array<FoundCylinder>) {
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
      final bounds = preview.occurrenceInstance(proposal.id).shape().bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final box = [for (i in 0...8)[
        (i & 1) == 0 ? low.get_x() : high.get_x(),
        (i & 2) == 0 ? low.get_y() : high.get_y(),
        (i & 4) == 0 ? low.get_z() : high.get_z()
      ]];
      return Ok(new PartInsertion(view, proposal, link.label, item.parts, box, source,
        findCylinders(preview, proposal.id)));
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

  public function key():String return label + ":" + pose.join(",") + ":" + [for (mate in mates) mate != null].join(",")
    + ":" + concentric?.member + ":" + concentric?.name + ":" + concentricChild?.name;

  /** Query the real yawed solid once per axis, never on pointer motion. Positions exclude translation. */
  internal function support(axis:Int, sign:Int):Null<Float> {
    if (supportYaw != pose[3]) {
      supports.clear();
      supportYaw = pose[3];
    }
    final key = (axis + 1) * sign;
    if (!supports.exists(key)) {
      final source = switch previewSource.setPlacement(id, "yaw", supportYaw) {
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
   * both transverse axes.
   */
  public function free(axis:Int):Bool {
    final parent = concentric;
    if (parent != null && (axis == 3 || PlacementGizmo.axes[axis] != parent.axis)) return false;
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
   * Make `child`, on the new part, concentric with `parent`. Only a solve that translates the part at its current
   * yaw can be previewed. A failure leaves the draft unchanged.
   */
  public function alignCylinder(parent:CylinderPick, child:CylinderPick):std.Result<Bool, String> {
    if (view.isClosed() || parent.member == id || parent.member.contains("/") || child.member != id)
      return Err("Pick a cylinder on an existing part and one on the new part");
    final moving = cylinders.find(c -> c.pick.name == child.name)?.pick;
    if (moving == null) return Err("Pick a cylinder offered by this insertion");
    final fixed = try parentCylinder(parent);
    final mated = try authored(previewSource, fixed, moving);
    try {
      final after = RecipeProjection.prepare(mated, null);
      defer after.dispose();
      // The draft has translation and yaw only. Its ghost cannot represent a tilted solve.
      final angle = pose[3] * Math.PI / 180;
      final x = new Vector(Math.cos(angle), Math.sin(angle), 0);
      final to = after.placementPose(id).location.plane;
      if (Vector.Z().subtract(to.normal).length() > 1e-9 || x.subtract(to.xDirection).length() > 1e-9)
        return Err("The cylinders are not parallel at this yaw, and a rotating mate cannot be previewed");
      final origin = after.placementOrigin(id);
      final next = pose.copy();
      for (i in 0...3) if (PlacementGizmo.axes[i] != fixed.axis) next[i] = origin[i];
      pose = next;
      concentric = fixed;
      concentricChild = moving;
      return Ok(true);
    } catch (error:Exception) return Err(error.message);
  }

  /** The part stays where the mate put it. */
  public function releaseCylinder():Void {
    concentric = null;
    concentricChild = null;
  }

  function parentCylinder(parent:CylinderPick):std.Result<CylinderPick, String> {
    try {
      final shape = view.shape(parent.member);
      final index = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, parent.name).index;
      final pick = CoaxialMate.capture(parent.member, shape, index);
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final d = Vector.fromNative(face.faceAxis().get_direction()).normalized();
      final axis = pick.axis == "x" ? Vector.X() : pick.axis == "y" ? Vector.Y() : Vector.Z();
      if (d.cross(axis).length() > 1e-9) return Err("Choose a cylinder parallel to a world axis");
      return Ok(pick);
    } catch (error:Exception) return Err(error.message);
  }

  public function place(axis:Int, value:Float):Void {
    if (axis < 0 || axis >= pose.length || !free(axis) || !Math.isFinite(value)) return;
    final next = pose.copy();
    next[axis] = value;
    pose = next;
  }

  public function corners():Array<Array<Float>> {
    final angle = pose[3] * Math.PI / 180;
    final c = Math.cos(angle), s = Math.sin(angle);
    return [for (p in box)[pose[0] + p[0] * c - p[1] * s, pose[1] + p[0] * s + p[1] * c, pose[2] + p[2]]];
  }

  /** Face mates go first, so the concentric mate refuses any transverse axis they already drive. */
  function authored(source:RecipeDocument, parent:Null<CylinderPick>,
      child:Null<CylinderPick>):std.Result<RecipeDocument, String> {
    var next = source;
    for (i in 0...pose.length) if (pose[i] != 0
      && (i == 3 || (mates[i] == null && (parent == null || PlacementGizmo.axes[i] == parent.axis))))
      next = try next.setPlacement(id, PlacementGizmo.axes[i], pose[i]);
    for (i in 0...mates.length) {
      final mate = mates[i];
      if (mate != null) next = try next.constrainFace(id, mate.parent, PlacementGizmo.axes[i], mate.sign, mate.gap);
    }
    if (parent != null && child != null) next = try next.constrainCylinders(parent, child);
    return Ok(next);
  }

  internal function positioned(source:RecipeDocument,
      current:Map<String, String>):std.Result<RecipeDocument, String> {
    for (key => value in parts) if (current.get(key) != value)
      return Err("Linked geometry changed. Cancel and insert again.");
    return authored(source, concentric, concentricChild);
  }

  public function commit(session:ProjectDocumentSession):std.Result<String, String> {
    final project = session.mechanical;
    if (project == null || !live(session)) return Err("Stale part insertion");
    _ = try SubassemblyEdit.apply(session, project, view.source, proposal, this);
    return Ok(id);
  }
}
