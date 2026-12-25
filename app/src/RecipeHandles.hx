package app;

import app.ApplicationSimulation.SimulationPoseVisual;
import app.ViewportParameters.PrecisionDrag;
import app.ViewportParameters.ViewportDraft;
import app.drawing.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.UiKey;
import machinekit.authoring.RecipeDocument;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import haxeon.platform.app.PlatformClock;

private class PlacementDrag {
  public var insertion:Null<PartInsertion>;
  public final base:RecipeDocument;
  public final id:String;
  public final axis:Int;
  public final gizmo:PlacementGizmo;
  public final x:Float;
  public final y:Float;
  public final start:Float;
  public final initial:Float;
  public final center:Array<Float>;
  public var value:Float;
  public var pointerDelta:Float = 0.0;
  public var step:Float = 0.0;
  public var input:String = "";
  public var persistent:Bool = false;
  public var alignment:Null<FaceAlignment> = null;
  public var aligned:Bool = false;
  public var geometry:Bool = false;
  public var dx:Float = 0.0;
  public var dy:Float = 0.0;
  public var target:Null<PlacementSnap> = null;

  public function new(base:RecipeDocument, id:String, axis:Int, gizmo:PlacementGizmo, x:Float, y:Float, start:Float,
      initial:Float, center:Array<Float>) {
    this.base = base;
    this.id = id;
    this.axis = axis;
    this.gizmo = gizmo;
    this.x = x;
    this.y = y;
    this.start = start;
    this.initial = initial;
    this.center = center;
    value = initial;
  }
}

/** The mesh is already placed in world space. Preview a relative motion about the authored origin. */
class RecipeHandles implements ViewportParameters implements PrecisionDrag implements ViewportDraft {
  final session:ProjectDocumentSession;
  final scene:EditorScene;
  final project:RecipeProject;
  final preview:Null<SimulationPoseVisual>->Void;
  final surface = new DrawingSurface();
  var drag:Null<PlacementDrag>;
  /** Jointed parts have one authored coordinate instead of a free placement. */
  final joints:JointHandles;

  public function new(session:ProjectDocumentSession, project:RecipeProject, preview:Null<SimulationPoseVisual>->Void) {
    this.session = session;
    this.project = project;
    this.preview = preview;
    scene = session.scene;
    joints = new JointHandles(session, project, preview);
  }

  public function key():String return scene.selectedId + ":" + scene.contentRevision + ":" + drag?.value + ":"
    + drag?.input + ":" + drag?.step + ":" + drag?.target?.x + ":" + drag?.target?.y + ":" + drag?.aligned + ":"
    + (drag?.alignment != null) + ":" + session.patternDraft?.revision + ":"
    + (session.patternDraft?.live(session) == true) + ":" + joints.key() + ":"
    + previewKey();

  function selected():Null<String> {
    final draft = session.activeInsertion();
    if (draft != null) return draft.id;
    if (!session.canSaveAssembly() || session.mechanical != project || !scene.isVisible(scene.selectedId)) return null;
    final id = project.current.memberOf(scene.selectedId);
    return id != null && project.current.source.document.byId(id)?.kind == "linkedPart" ? id : null;
  }

  function gizmo(id:String, camera:PerspectiveCamera, width:Float, height:Float):PlacementGizmo {
    final base = project.current.source;
    final draft = session.activeInsertion();
    if (draft != null) return new PlacementGizmo(camera, width, height,
      [for (i in 0...3) draft.pose[i] / 1000], [for (i in 0...4) draft.free(i)], draft.travelVector());
    final origin = [for (v in project.current.placementOrigin(id)) v / 1000];
    final active = drag;
    if (active != null && active.axis < 3) {
      final v = active.gizmo.direction(active.axis);
      for (i in 0...3) origin[i] += v[i] * (active.value - active.initial) / 1000;
    }
    return new PlacementGizmo(camera, width, height, origin,
      [for (axis in PlacementGizmo.axes) base.placementValue(id, axis) != null], project.current.travelVector(id));
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final draft = session.activeInsertion();
    if (draft == null) joints.paint(canvas, fonts, camera, width, height);
    surface.beginPaint();
    PatternGhosts.paint(canvas, session, camera, width, height);
    final id = selected();
    if (id != null) gizmo(id, camera, width, height).paint(canvas, fonts, surface, drag?.axis ?? -1, drag?.value ?? 0,
      drag?.input ?? "", drag?.step ?? 0, drag?.target, drag?.alignment != null, canAccept(), drag?.persistent == true);
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final draft = session.activeInsertion();
    if (draft == null && drag == null && joints.begin(camera, width, height, x, y)) return true;
    final id = selected();
    final item = scene.object(scene.selectedId);
    if (id == null || (draft == null && item == null) || drag != null) return false;
    final tool = gizmo(id, camera, width, height);
    final axis = tool.hit(x, y);
    if (axis < 0) return false;
    final base = project.current.source;
    final start = tool.coordinate(axis, x, y);
    final initial = draft == null ? base.placementValue(id, PlacementGizmo.axes[axis]) : draft.pose[axis];
    if (start == null || initial == null) return false;
    drag = new PlacementDrag(base, id, axis, tool, x, y, start, initial, item == null ? [] : [item.x, item.y, item.z]);
    drag.insertion = draft;
    return true;
  }

  public function move(dx:Float, dy:Float):Void {
    if (joints.dragging()) {
      joints.move(dx, dy);
      return;
    }
    final active = drag;
    if (active == null) return;
    if (active.insertion != session.activeInsertion() || selected() != active.id
      || active.base != project.current.source) {
      finish(false);
      return;
    }
    final axis = active.axis;
    final next = active.gizmo.coordinate(axis, active.x + dx, active.y + dy);
    if (next == null) return;
    var delta = next - active.start;
    if (axis == 3) delta += 360 * Math.round((active.pointerDelta - delta) / 360);
    active.dx = dx;
    active.dy = dy;
    active.pointerDelta = delta;
    if (active.input == "" || active.alignment != null) updatePreview(active);
  }

  public function snapTo(stepMetres:Float, geometry:Bool = false):Void {
    if (joints.dragging()) {
      joints.snapTo(stepMetres);
      return;
    }
    final active = drag;
    if (active == null) return;
    final step = stepMetres <= 0 ? 0.0 : active.axis == 3 ? 15.0 : stepMetres * 1000;
    if (active.step == step && active.geometry == geometry) return;
    active.geometry = geometry;
    active.step = step;
    if (active.input == "" || active.alignment != null) updatePreview(active);
  }

  public function typeValue(key:UiKey):Bool {
    if (joints.dragging()) return joints.typeValue(key);
    final active = drag;
    if (active == null) return false;
    if ((key == UiKey.G || key == UiKey.P) && active.axis < 3) {
      final persistent = key == UiKey.P;
      try {
        active.alignment = active.alignment != null && active.persistent == persistent ? null
          : new FaceAlignment(project.current, active.id, active.axis, active.insertion, active.initial);
      } catch (error:Exception) {
        finish(false);
        session.placementError = error.message;
        return true;
      }
      active.persistent = active.alignment != null && persistent;
      active.input = "";
      updatePreview(active);
      return true;
    }
    final next = DraftInput.decimal(active.input, key);
    if (next == null) return false;
    active.input = next;
    updatePreview(active);
    return true;
  }

  static function typed(text:String):Float return text.endsWith(".") ? Math.NaN : Float.parse(text).unwrapOr(Math.NaN);

  public function canAccept():Bool {
    if (joints.dragging()) return joints.canAccept();
    final active = drag;
    return active != null && (active.alignment == null || active.aligned)
      && (active.input == "" || Math.isFinite(typed(active.input)));
  }

  function updatePreview(active:PlacementDrag):Void {
    final axis = active.axis;
    final alignment = active.alignment;
    final snap = alignment != null
      || (active.geometry && axis < 3 && active.input == "" && (active.dx != 0 || active.dy != 0))
      ? active.gizmo.snap(scene, active.insertion == null ? RecipeScene.objectId(active.id) : null,
      active.x + active.dx, active.y + active.dy,
      alignment != null) : null;
    active.target = snap;
    final offset = alignment == null
      || snap == null ? null : alignment.translation(snap, active.input == "" ? 0.0 : typed(active.input));
    active.aligned = offset != null;
    final target = if (alignment != null) active.initial + (offset ?? 0.0)
      else if (active.input != "") typed(active.input)
      else if (snap != null) Math.round(snap.point[axis] * 1000000) / 1000
      else if (active.pointerDelta == 0) active.initial
      else if (active.step > 0) Math.round((active.initial + active.pointerDelta) / active.step) * active.step
      else active.initial + Math.round(active.pointerDelta * 10) / 10;
    if (!Math.isFinite(target) || active.value == target) return;
    active.value = target;
    if (active.insertion != null) {
      active.insertion.place(axis, target);
      return;
    }
    final delta = target - active.initial;
    final p = active.center.copy();
    final radians = axis == 3 ? delta * Math.PI / 180 : 0.0;
    if (axis < 3) {
      final v = active.gizmo.direction(axis);
      for (i in 0...3) p[i] += v[i] * delta / 1000;
    } else {
      final origin = active.gizmo.origin;
      final x = p[0] - origin[0], y = p[1] - origin[1];
      p[0] = origin[0] + x * Math.cos(radians) - y * Math.sin(radians);
      p[1] = origin[1] + x * Math.sin(radians) + y * Math.cos(radians);
    }
    session.invalidateInterference();
    preview({
      id: RecipeScene.objectId(active.id),
      position: p,
      rotation: [0, 0, Math.sin(radians / 2), Math.cos(radians / 2)]
    });
  }

  public function finish(commit:Bool):Void {
    if (joints.dragging()) {
      joints.finish(commit);
      return;
    }
    final active = drag;
    final valid = canAccept();
    drag = null;
    if (active == null) return;
    final draft = active.insertion;
    if (draft != null) {
      final pending = active.alignment;
      if (!commit || !valid) draft.place(active.axis, active.initial);
      else if (active.persistent && pending != null)
        draft.constrain(active.axis, pending, active.input == "" ? 0.0 : typed(active.input));
      return;
    }
    clearCheck();
    preview(null);
    if (!commit || !valid || selected() != active.id || active.base != project.current.source
      || (!active.persistent && active.value == active.initial)) return;
    final axis = PlacementGizmo.axes[active.axis];
    final alignment = active.alignment;
    final proposal = if (active.persistent && alignment != null) active.base.constrainFace(active.id,
      alignment.parent ?? "", axis, alignment.sign, active.input == "" ? 0.0 : typed(active.input))
      else active.base.setPlacement(active.id, axis, active.value);
    switch project.apply(active.base, proposal) {
      case Err(reason): session.placementError = reason;
      case Ok(_): session.placementError = null;
    }
  }

  var checker:Null<PlacementInterference>;
  var checkedDraft:Null<PartInsertion>;
  var checkedDrag:Null<PlacementDrag>;
  var checkedPose:String = "";
  var checkRevision:Int = 0;
  var nextCheck:Float = 0;

  function clearCheck():Void {
    checker = null;
    checkedDraft = null;
    checkedDrag = null;
    checkedPose = "";
    nextCheck = 0;
    if (session.placementReport != null) {
      session.placementReport = null;
      checkRevision++;
    }
  }

  /** At most one exact check per displayed pose. Coalesce expensive pointer motion on the owner thread. */
  public function preparePreview():Bool {
    final draft = session.activeInsertion();
    scene.insertionPreview.prepare(scene, draft);
    if (draft != null) return sample(draft, null, draft.id, draft.key(), check -> check.insertion(draft));
    final moving = drag;
    if (moving != null && moving.insertion == null && moving.base == project.current.source && selected() == moving.id)
      return sample(null, moving, moving.id, "" + moving.value, check -> checkMove(check, moving));
    clearCheck();
    return false;
  }

  function sample(draft:Null<PartInsertion>, moving:Null<PlacementDrag>, id:String, pose:String,
      evaluate:PlacementInterference->InterferenceReport):Bool {
    final same = checker?.current == project.current && checkedDraft == draft && checkedDrag == moving;
    if (same && checkedPose == pose && session.placementReport != null) return false;
    final now = PlatformClock.now();
    if (same && drag != null && now < nextCheck) {
      // Never show a result for the previous position while waiting for the next sample.
      if (session.placementReport != null) {
        session.placementReport = null;
        checkRevision++;
      }
      return true;
    }
    final check = same && checker != null ? checker : new PlacementInterference(project.current);
    checker = check;
    checkedDraft = draft;
    checkedDrag = moving;
    checkedPose = pose;
    try {
      session.placementReport = evaluate(check);
    } catch (error:Exception) {
      final failed = new InterferenceReport();
      failed.missing.push({id: id, reason: error.message});
      session.placementReport = failed;
    }
    checkRevision++;
    nextCheck = now + 0.075;
    return false;
  }

  function checkMove(check:PlacementInterference, active:PlacementDrag):InterferenceReport {
    final change = active.value - active.initial;
    final turn = active.axis == 3;
    final delta = turn ? [0.0, 0.0, 0.0] : [for (v in active.gizmo.direction(active.axis)) v * change];
    return check.move(active.id, delta, turn ? change * Math.PI / 180 : 0.0,
      [for (v in active.gizmo.origin) v * 1000]);
  }

  public function previewKey():String {
    final draft = session.activeInsertion();
    return draft == null && session.placementReport == null ? "" : (draft?.key() ?? "") + ":" + checkRevision;
  }

  public function applyPreview(view:nativekit.scene.SceneView):Void {
    final draft = session.activeInsertion();
    if (draft != null) scene.insertionPreview.apply(view, draft);
    final report = session.placementReport;
    if (report != null && report.interfering.length > 0) scene.insertionPreview.highlight(scene, view, report, draft);
  }

  public function previewBounds():Null<Array<Float>> {
    final draft = session.activeInsertion();
    if (draft == null) return null;
    final corners = draft.corners();
    final bounds = [for (i in 0...6) corners[0][i % 3] * CadSceneGeometry.METRES_PER_MILLIMETRE];
    for (point in corners) for (axis in 0...3) {
      final value = point[axis] * CadSceneGeometry.METRES_PER_MILLIMETRE;
      bounds[axis] = Math.min(bounds[axis], value);
      bounds[axis + 3] = Math.max(bounds[axis + 3], value);
    }
    return bounds;
  }

  public function cancelDraft():Bool {
    if (session.activeInsertion() == null) return false;
    clearCheck();
    session.insertion = null;
    session.placementError = null;
    return true;
  }

  public function dispose():Void {
    finish(false);
    clearCheck();
    joints.dispose();
    surface.dispose();
  }
}
