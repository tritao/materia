package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSceneSurface;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import app.core.drawing.DrawingSurface;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import app.core.ui.ViewportParameters;
import app.core.ui.ViewportParameters.PrecisionDrag;
import app.core.ui.ViewportParameters.ViewportDraft;
import machinekit.recipe.ui.InterferenceResults.PlacementInterference;
import machinekit.recipe.ui.PatternDraft.PatternGhosts;
import machinekit.recipe.ui.PlacementGizmo.FaceAlignment;
import machinekit.recipe.ui.PlacementGizmo.PlacementMotion;
import machinekit.recipe.ui.PlacementGizmo.PlacementPreview;
import machinekit.recipe.ui.PlacementGizmo.PlacementSnap;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import cadkit.scene.CadSceneGeometry;
import haxeon.platform.app.PlatformClock;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.UiKey;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.authoring.RecipeDocument;
import simkit.ui.JointHandles;
import spatialkit.Transform3;
import spatialkit.Vec3;

private typedef PlacementDragSpec = {
  final base:RecipeDocument;
  final id:String;
  final axis:Int;
  final gizmo:PlacementGizmo;
  final x:Float;
  final y:Float;
  final start:Float;
  final initial:Float;
  final center:Array<Float>;
}

private class PlacementDrag {
  public final base:RecipeDocument;
  public final id:String;
  public final axis:Int;
  public final gizmo:PlacementGizmo;
  public final x:Float;
  public final y:Float;
  public final start:Float;
  public final initial:Float;
  public final center:Array<Float>;
  public var insertion:Null<PartInsertion>;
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

  public function new(spec:PlacementDragSpec) {
    base = spec.base;
    id = spec.id;
    axis = spec.axis;
    gizmo = spec.gizmo;
    x = spec.x;
    y = spec.y;
    start = spec.start;
    initial = spec.initial;
    center = spec.center;
    value = spec.initial;
  }

  /** From the accepted pose to the displayed one. */
  public function motion():Transform3 {
    final change = value - initial;
    return axis == 3 ? PlacementMotion.turn([for (v in gizmo.origin) v * 1000], change, gizmo.yawAxis())
      : PlacementMotion.slide(gizmo.direction(axis), change);
  }
}

/** The mesh is already placed in world space. Preview a relative motion about the authored origin. */
class RecipeHandles implements ViewportParameters implements PrecisionDrag implements ViewportDraft implements std.Disposable {
  final scene:RecipeSceneSurface;
  final surface = DrawingSurface();
  var drag:Null<PlacementDrag>;
  /** Jointed parts have one authored coordinate instead of a free placement. */
  final joints:JointHandles;

  public function new(final session:RecipeSessionSurface, final project:RecipeProject,
      final preview:(Null<Array<SimulationPoseVisual>>) -> Void) {
    scene = session.recipeScene;
    joints = JointHandles(session, showMotion);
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
    if (draft != null) {
      return PlacementGizmo(camera, width, height,
        [for (i in 0...3) draft.pose[i] / 1000], [for (i in 0...4) draft.free(i)], draft.travelVector());
    }
    var origin = project.current.placementOrigin(id);
    final active = drag;
    if (active != null && active.axis < 3) origin = active.motion().transformPointVec(Vec3.fromArray(origin)).toArray();
    final parent = base.placementParent(id);
    return PlacementGizmo(camera, width, height, [for (v in origin) v / 1000],
      [for (axis in PlacementGizmo.axes) base.editablePlacementValue(id, axis) != null],
      project.current.travelVector(id),
      parent == null ? null : project.current.placementPose(parent).location.plane);
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final draft = session.activeInsertion();
    if (draft == null && session.mechanical == project) joints.paint(canvas, fonts, camera, width, height);
    surface.beginPaint();
    PatternGhosts.paint(canvas, session, camera, width, height);
    final id = selected();
    if (id != null) {
      gizmo(id, camera, width, height).paint(canvas, fonts, surface, {
        active: drag?.axis ?? -1,
        value: drag?.value ?? 0,
        input: drag?.input ?? "",
        step: drag?.step ?? 0,
        target: drag?.target,
        gap: drag?.alignment != null,
        valid: canAccept(),
        persistent: drag?.persistent == true
      });
    }
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final draft = session.activeInsertion();
    if (draft == null && drag == null && session.mechanical == project
      && joints.begin(camera, width, height, x, y)) {
      return true;
    }
    final id = selected();
    final item = scene.sceneObject(scene.selectedId);
    if (id == null || (draft == null && item == null) || drag != null) return false;
    final tool = gizmo(id, camera, width, height);
    final axis = tool.hit(x, y);
    if (axis < 0) return false;
    final base = project.current.source;
    final start = tool.coordinate(axis, x, y);
    final initial = draft == null ? base.editablePlacementValue(id, PlacementGizmo.axes[axis]) : draft.pose[axis];
    if (start == null || initial == null) return false;
    drag = PlacementDrag({
      base: base,
      id: id,
      axis: axis,
      gizmo: tool,
      x: x,
      y: y,
      start: start,
      initial: initial,
      center: item == null ? [] : [item.x, item.y, item.z]
    });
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
    final step = if (stepMetres <= 0) 0.0 else if (active.axis == 3) 15.0 else stepMetres * 1000;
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
      if (active.insertion == null && active.base.placementParent(active.id) != null) {
        finish(false);
        session.placementError = "Face alignment is not available for attached parts";
        return true;
      }
      final persistent = key == UiKey.P;
      try {
        active.alignment = active.alignment != null && active.persistent == persistent ? null
          : FaceAlignment(project.current, active.id, active.axis, active.insertion, active.initial);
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

  /** An attached part's coordinate is local, so project the target onto its parent's axis. */
  static function snapped(active:PlacementDrag, snap:PlacementSnap):Float {
    final axis = active.axis;
    if (active.insertion != null || active.base.placementParent(active.id) == null)
      return Math.fround(snap.point[axis] * 1000000.0) / 1000.0;
    final direction = active.gizmo.direction(axis);
    var along = 0.0;
    for (i in 0...3) along += (snap.point[i] - active.gizmo.origin[i]) * direction[i];
    return (active.initial + along * 1000.0).roundTo(3);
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
    final snap = (alignment != null
      || (active.geometry && axis < 3 && active.input == "" && (active.dx != 0 || active.dy != 0)))
      ? active.gizmo.snap(scene, active.insertion == null ? RecipeScene.objectId(active.id) : null,
      active.x + active.dx, active.y + active.dy,
      alignment != null) : null;
    active.target = snap;
    final offset = (alignment == null
      || snap == null) ? null : alignment.translation(snap, active.input == "" ? 0.0 : typed(active.input));
    active.aligned = offset != null;
    final target = if (alignment != null) active.initial + (offset ?? 0.0)
      else if (active.input != "") typed(active.input)
      else if (snap != null) snapped(active, snap)
      else if (active.pointerDelta == 0) active.initial
      else if (active.step > 0) Math.round((active.initial + active.pointerDelta) / active.step) * active.step
      else active.initial + active.pointerDelta.roundTo(1);
    if (!Math.isFinite(target) || active.value == target) return;
    active.value = target;
    if (active.insertion != null) {
      active.insertion.place(axis, target);
      return;
    }
    showMotion({
      base: active.base,
      id: active.id,
      center: active.center,
      motion: active.motion(),
      value: target,
      proposal: () -> proposal(active)
    });
  }

  var moving:Null<PlacementPreview>;
  var settleAt:Null<Float>;

  function showMotion(next:Null<PlacementPreview>):Void {
    moving = next;
    settleAt = null;
    if (next == null) {
      clearCheck();
      preview(null);
      return;
    }
    session.invalidateInterference();
    final assembly = project.current.assembly;
    if (assembly != null && assembly.relations.usedBy(next.id).length > 0) {
      clearCheck();
      settleAt = PlatformClock.now() + 0.1;
    }
    preview([PlacementMotion.preview(next.id, next.center, next.motion)]);
  }

  static function proposal(active:PlacementDrag):std.Result<RecipeDocument, String> {
    final axis = PlacementGizmo.axes[active.axis];
    final alignment = active.alignment;
    if (active.persistent && alignment != null) {
      return active.base.constrainFace(active.id,
        alignment.parent ?? "", axis, alignment.sign, active.input == "" ? 0.0 : typed(active.input));
    }
    return active.base.setEditablePlacement(active.id, axis, active.value);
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
    showMotion(null);
    if (!commit || !valid || selected() != active.id || active.base != project.current.source
      || (!active.persistent && active.value == active.initial)) {
      return;
    }
    switch project.apply(active.base, proposal(active)) {
      case Err(reason): session.placementError = reason;
      case Ok(_): session.placementError = null;
    }
  }

  var checker:Null<PlacementInterference>;
  var checkedDraft:Null<PartInsertion>;
  var checkedPose:String = "";
  var checkRevision:Int = 0;
  var nextCheck:Float = 0;

  function clearCheck():Void {
    checker = null;
    checkedDraft = null;
    checkedPose = "";
    nextCheck = 0;
    if (RecipeSessionState.placementReport(session) != null) {
      RecipeSessionState.clearPlacementReport(session);
      checkRevision++;
    }
  }

  /** At most one exact check per displayed pose. Coalesce expensive pointer motion on the owner thread. */
  public function preparePreview():Bool {
    final draft = session.activeInsertion();
    scene.insertionPreview.prepare(scene, draft);
    if (draft != null) return sample(draft, draft.id, draft.key(), check -> check.insertion(draft));
    final active = moving;
    if (active != null && active.base == project.current.source && selected() == active.id && canAccept()) {
      final deadline = settleAt;
      if (deadline != null && PlatformClock.now() < deadline) return true;
      return sample(null, active.id, "" + active.value, check -> {
        if (deadline == null) return check.move(active.id, active.motion);
        final source = switch active.proposal() {
          case Ok(value): value;
          case Err(reason): throw Exception(reason);
        };
        final group = check.group(active.id, source);
        final poses:Array<SimulationPoseVisual> = [];
        for (id => motion in group.motions) {
          final item = scene.sceneObject(RecipeScene.objectId(id));
          if (item != null) poses.push(PlacementMotion.preview(id, [item.x, item.y, item.z], motion));
        }
        preview(poses);
        return group.report;
      });
    }
    clearCheck();
    return false;
  }

  function sample(draft:Null<PartInsertion>, id:String, pose:String,
      evaluate:(PlacementInterference) -> InterferenceReport):Bool {
    final same = checker?.current == project.current && checkedDraft == draft;
    if (same && checkedPose == pose && RecipeSessionState.placementReport(session) != null) return false;
    final now = PlatformClock.now();
    if (same && (drag != null || joints.dragging()) && now < nextCheck) {
      // Never show a result for the previous position while waiting for the next sample.
      if (RecipeSessionState.placementReport(session) != null) {
        RecipeSessionState.clearPlacementReport(session);
        checkRevision++;
      }
      return true;
    }
    final check = same && checker != null ? checker : PlacementInterference(project.current);
    checker = check;
    checkedDraft = draft;
    checkedPose = pose;
    try {
      RecipeSessionState.setPlacementReport(session, evaluate(check));
    } catch (error:Exception) {
      final failed = InterferenceReport();
      failed.missing.push({id: id, reason: error.message});
      RecipeSessionState.setPlacementReport(session, failed);
    }
    checkRevision++;
    nextCheck = now + 0.075;
    return false;
  }

  public function previewKey():String {
    final draft = session.activeInsertion();
    return draft == null && RecipeSessionState.placementReport(session) == null
      ? "" : (draft?.key() ?? "") + ":" + checkRevision;
  }

  public function applyPreview(view:nativekit.scene.SceneView):Void {
    final draft = session.activeInsertion();
    if (draft != null) scene.insertionPreview.apply(view, draft);
    final report = RecipeSessionState.placementReport(session);
    if (report != null && report.interfering.length > 0) scene.insertionPreview.highlight(scene, view, report, draft);
  }

  public function previewBounds():Null<Array<Float>> {
    final draft = session.activeInsertion();
    if (draft == null) return null;
    final corners = draft.corners();
    final bounds = [for (i in 0...6) corners[0][i % 3] * CadSceneGeometry.METRES_PER_MILLIMETRE];
    for (point in corners) {
      for (axis in 0...3) {
        final value = point[axis] * CadSceneGeometry.METRES_PER_MILLIMETRE;
        bounds[axis] = Math.min(bounds[axis], value);
        bounds[axis + 3] = Math.max(bounds[axis + 3], value);
      }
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
