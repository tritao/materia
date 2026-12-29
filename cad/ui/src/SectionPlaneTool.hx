package materia.cad.ui;

import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.editor.viewport.ViewportSectionState;
import app.core.ui.DraftInput;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.project.drawing.MechanicalDrawingDocument.DrawingSectionViewInput;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;
import std.schema.BlockHeader;

/** A flat face a section plane can be dropped on, in world metres with its outward normal. */
struct SectionAnchor {
  public final pointM:Vec3;
  public final normal:Vec3;
}

/** Flat faces of objects that are not the open part, such as assembly occurrences. */
interface SectionFaceSource {
  public function sectionFace(objectId:String, faceIndex:Int):Null<SectionAnchor>;
}

/** A paper direction pair of one orthographic drawing view, in model axes. */
private struct ParentView {
  public final id:String;
  public final right:Vec3;
  public final up:Vec3;
  public final direction:Vec3;
}

/**
 * The section plane's gizmo: it drops the plane on a face or a principal plane, slides it along its normal and takes a
 * typed offset. The cut itself lives in `ViewportSectionState` and stays when the gizmo is put away.
 */
class SectionPlaneTool implements ViewportToolHandle implements std.Observable {
  public static final KEY = ExtensionKey<SectionPlaneTool>("materia.cad.section-plane",
    raw -> raw as? SectionPlaneTool);
  public static final FACES_KEY = ExtensionKey<SectionFaceSource>("materia.cad.section-faces",
    raw -> raw as? SectionFaceSource);

  /** Whether the gizmo has the pointer. */
  public private(set) var engaged:Bool = false;
  public private(set) var typed:String = "";
  public private(set) var message:String = "";
  public private(set) var visualRevision:Int = 0;
  public private(set) var inference:Null<InferenceResult> = null;

  public private(set) var dragging:Bool = false;
  @:unobservable var grabT:Float = 0.0;
  @:unobservable var grabOffsetMm:Float = 0.0;

  public function new(@:unobservable final scene:SceneSurface) {}

  @:borrowed public static function of(scene:SceneSurface):SectionPlaneTool
    return scene.extensions.getOrCreate(KEY, () -> SectionPlaneTool(scene));

  @:borrowed public static function existing(scene:SceneSurface):Null<SectionPlaneTool>
    return scene.extensions.get(KEY);

  @:borrowed public function state():ViewportSectionState return ViewportSectionState.of(scene);

  // --- ViewportToolHandle ----------------------------------------------------------------------

  public function id():String return CadViewportTools.SECTION;

  public function isActive():Bool return engaged && state().sectionActive;

  /** Puts the gizmo away. The cut stays. */
  public function deactivate(_commit:Bool):Void {
    cancelDrag();
    engaged = false;
    typed = "";
    message = "";
    visualRevision++;
  }

  public function statusSummary():Null<String> {
    if (message != "") return message;
    if (typed != "") return 'Offset $typed • Enter to apply';
    return "Click a flat face to cut there, drag the arrow, or type an offset. Enter keeps the cut, Esc removes it";
  }

  // --- Placing ---------------------------------------------------------------------------------

  /** Gives the gizmo the pointer, putting away the tool that had it. */
  public function engage():Void {
    if (!state().sectionActive) return;
    engaged = true;
    visualRevision++;
    CadViewportTools.claimSection(scene, this);
  }

  /** Turns the section on through the middle of what is shown, or off. False when there is nothing to cut. */
  public function toggle():Bool {
    if (state().sectionActive) {
      off();
      return true;
    }
    return dropPrincipal(2);
  }

  public function off():Void {
    final tools = ActiveViewportTool.of(scene);
    if (!tools.deactivateIf(id())) deactivate(false);
    state().disable();
  }

  /** A world plane through the middle of what is shown: 0 = YZ, 1 = XZ, 2 = XY. */
  public function dropPrincipal(axis:Int):Bool {
    final bounds = sceneBounds(scene);
    if (bounds == null) {
      message = "Nothing is shown to cut";
      return false;
    }
    final center = Vec3((bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2);
    final normal = switch axis {
      case 0: Vec3.unitX();
      case 1: Vec3(0.0, -1.0, 0.0);
      default: Vec3.unitZ();
    };
    return drop(center, normal, bounds);
  }

  public function dropOnFace(anchor:SectionAnchor):Bool {
    final bounds = sceneBounds(scene);
    return bounds != null && drop(anchor.pointM, anchor.normal, bounds);
  }

  function drop(point:Vec3, normal:Vec3, bounds:Array<Float>):Bool {
    if (!state().enableOnPlane([point.x, point.y, point.z], [normal.x, normal.y, normal.z], "A", bounds)) return false;
    typed = "";
    message = "";
    inference = null;
    engage();
    return true;
  }

  public function flip():Void {
    state().flip();
    visualRevision++;
  }

  /** The box around every shown object, in metres; null when nothing is shown. */
  public static function sceneBounds(scene:SceneSurface):Null<Array<Float>> {
    var bounds:Null<Array<Float>> = null;
    for (item in scene.sceneItems()) {
      if (!scene.isVisible(item.id) || (item.width <= 0.0 && item.height <= 0.0 && item.depth <= 0.0)) continue;
      final half = halfExtent(item);
      final low = [item.x - half.x, item.y - half.y, item.z - half.z];
      final high = [item.x + half.x, item.y + half.y, item.z + half.z];
      final known = bounds;
      bounds = known == null ? low.concat(high) : [
        Math.min(known[0], low[0]), Math.min(known[1], low[1]), Math.min(known[2], low[2]),
        Math.max(known[3], high[0]), Math.max(known[4], high[1]), Math.max(known[5], high[2])
      ];
    }
    return bounds;
  }

  static function halfExtent(item:SceneItemView):Vec3 {
    final hx = item.width / 2;
    final hy = item.height / 2;
    final hz = item.depth / 2;
    final q = item.rotation;
    if (q == null || q.length < 4) return Vec3(hx, hy, hz);
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    return Vec3(Math.abs(1 - 2 * (y * y + z * z)) * hx + Math.abs(2 * (x * y - z * w)) * hy
      + Math.abs(2 * (x * z + y * w)) * hz,
      Math.abs(2 * (x * y + z * w)) * hx + Math.abs(1 - 2 * (x * x + z * z)) * hy
      + Math.abs(2 * (y * z - x * w)) * hz,
      Math.abs(2 * (x * z - y * w)) * hx + Math.abs(2 * (y * z + x * w)) * hy
      + Math.abs(1 - 2 * (x * x + y * y)) * hz);
  }

  // --- Gizmo -----------------------------------------------------------------------------------

  /** The middle of the drawn plane and the tip of its drag arrow, which points the way a positive offset goes. */
  public function arrow():Null<{foot:Vec3, tip:Vec3}> {
    final current = state();
    final bounds = current.boundsM;
    if (!current.sectionActive || bounds.length < 6) return null;
    final normal = Vec3(current.normal[0], current.normal[1], current.normal[2]);
    final point = current.planePointM();
    final center = Vec3((bounds[0] + bounds[3]) / 2, (bounds[1] + bounds[4]) / 2, (bounds[2] + bounds[5]) / 2);
    final foot = center.sub(normal.scale(center.sub(point).dot(normal)));
    final reach = Math.max(0.01,
      Vec3(bounds[3] - bounds[0], bounds[4] - bounds[1], bounds[5] - bounds[2]).length() / 4);
    return {foot: foot, tip: foot.add(normal.scale(reach))};
  }

  /** The corners of the drawn plane: a square around the shown bounds. */
  public function outline():Array<Vec3> {
    final found = arrow();
    final bounds = state().boundsM;
    if (found == null) return [];
    final normal = Vec3(state().normal[0], state().normal[1], state().normal[2]);
    final away = Math.abs(normal.z) < 0.9 ? Vec3.unitZ() : Vec3.unitY();
    final u = away.cross(normal).normalized();
    final v = normal.cross(u);
    final half = Vec3(bounds[3] - bounds[0], bounds[4] - bounds[1], bounds[5] - bounds[2]).length() * 0.55;
    return [
      for (corner in [[-1.0, -1.0], [1.0, -1.0], [1.0, 1.0], [-1.0, 1.0]])
        found.foot.add(u.scale(corner[0] * half)).add(v.scale(corner[1] * half))
    ];
  }

  public function readout():String {
    final current = state();
    final value = current.offsetMm.roundTo(1);
    return '${current.label}-${current.label} · ${value < 0 ? "" : "+"}${value == 0.0 ? 0.0 : value} mm';
  }

  // --- Dragging and typing ---------------------------------------------------------------------

  /** Takes hold of the arrow with a ray in world metres. */
  public function beginDrag(rayOrigin:Vec3, rayDir:Vec3):Bool {
    final current = state();
    if (!current.sectionActive) return false;
    final t = SpatialInference3D.rayLineParameter(rayOrigin, rayDir.normalized(), anchorPoint(), axis());
    if (t == null) return false;
    grabT = t;
    grabOffsetMm = current.offsetMm;
    typed = "";
    message = "";
    dragging = true;
    return true;
  }

  /** Slides the plane with the pointer; corners of the shown bounds stop it flush. */
  public function drag(rayOrigin:Vec3, rayDir:Vec3, toleranceM:Float, gridStepM:Float = 0.0):Bool {
    if (!dragging || typed != "") return false;
    final drag = SpatialInference3D.projectDragAlongAxis(anchorPoint(), axis(), rayOrigin, rayDir, corners(),
      toleranceM);
    inference = ViewportInferenceOverlay.fromDrag(drag);
    var mm:Float;
    if (drag.kind == FlushHeight) {
      mm = drag.value * 1000.0;
    } else {
      mm = grabOffsetMm + (drag.value - grabT) * 1000.0;
      final step = gridStepM * 1000.0;
      mm = step > 0.0 ? Math.fround(mm / step) * step : mm.roundTo(1);
    }
    visualRevision++;
    return state().setOffsetMm(mm);
  }

  public function endDrag():Void {
    dragging = false;
    inference = null;
    visualRevision++;
  }

  public function cancelDrag():Void {
    if (!dragging) return;
    _ = state().setOffsetMm(grabOffsetMm);
    endDrag();
  }

  /** Moves the plane to a typed signed offset such as `15mm` or `-8`. */
  public function applyOffsetText(text:String):Bool {
    final command = DraftInput.parseVcb(text);
    final mm = command == null ? null : DraftInput.vcbMillimetres(command, "mm");
    if (mm == null || !state().setOffsetMm(mm)) {
      message = "Type an offset, such as 15mm";
      visualRevision++;
      return false;
    }
    message = "";
    visualRevision++;
    return true;
  }

  /** A key while the gizmo is out; false for one it has no use for, so shortcuts still work. */
  public function key(key:UiKey, modifiers:UiModifier):Bool {
    if (!isActive() || modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Alt)
      || modifiers.contains(UiModifier.Super)) {
      return false;
    }
    if (key == UiKey.Escape) {
      if (typed != "") typed = "";
      else if (dragging) cancelDrag();
      else off();
      message = "";
      visualRevision++;
      return true;
    }
    if (key == UiKey.Enter || key == UiKey.KpEnter) {
      if (typed == "") {
        endDrag();
        _ = ActiveViewportTool.of(scene).deactivateIf(id(), true);
      } else if (applyOffsetText(typed)) {
        typed = "";
        endDrag();
      }
      return true;
    }
    final next = DraftInput.vcbKey(typed, key, modifiers.contains(UiModifier.Shift));
    if (next == null || (typed == "" && !startsNumber(key))) return false;
    typed = next;
    visualRevision++;
    return true;
  }

  static function startsNumber(key:UiKey):Bool {
    final code = key.rawValue;
    return (code >= UiKey.Value0.rawValue && code <= UiKey.Value9.rawValue)
      || (code >= UiKey.Kp0.rawValue && code <= UiKey.Kp9.rawValue)
      || key == UiKey.Minus || key == UiKey.KpSubtract || key == UiKey.Period || key == UiKey.KpDecimal;
  }

  function anchorPoint():Vec3 {
    final origin = state().originM;
    return Vec3(origin[0], origin[1], origin[2]);
  }

  function axis():Vec3 {
    final normal = state().normal;
    return Vec3(normal[0], normal[1], normal[2]);
  }

  function corners():Array<SnapFeature> {
    final bounds = state().boundsM;
    if (bounds.length < 6) return [];
    return [
      for (index in 0...8)
        SnapFeature.Vertex(Vec3(bounds[(index & 1) == 0 ? 0 : 3], bounds[(index & 2) == 0 ? 1 : 4],
        bounds[(index & 4) == 0 ? 2 : 5]))
    ];
  }

  // --- Drawing ---------------------------------------------------------------------------------

  /**
   * The `section_view` entry for the live cut, at any angle: the exact plane, plus the cutting-plane line on the
   * orthographic view that sees it edge-on (none when no view does), with arrows towards the side that stays.
   */
  public static function toDrawingSectionViewInput(state:ViewportSectionState):Result<DrawingSectionViewInput, String> {
    if (!state.sectionActive) return Err("Turn the section plane on first");
    final kept = state.keptNormal();
    final top = ParentView(id: "Top", right: Vec3.unitX(), up: Vec3.unitY(), direction: Vec3.unitZ());
    final front = ParentView(id: "Front", right: Vec3.unitX(), up: Vec3.unitZ(), direction: Vec3(0.0, -1.0, 0.0));
    final right = ParentView(id: "Right", right: Vec3.unitY(), up: Vec3.unitZ(), direction: Vec3.unitX());
    final ax = Math.abs(kept.x);
    final ay = Math.abs(kept.y);
    final az = Math.abs(kept.z);
    final order = if (az >= ax && az >= ay) [front, right, top];
    else if (ay >= ax) [top, right, front];
    else [front, top, right];
    final parent = order.find(view -> Math.abs(kept.dot(view.direction)) < 1e-6);
    final header = BlockHeader(kind: "section_view", labels: [state.label], id: null);
    final normal = state.normal.copy();
    final cutPointMm = [for (value in state.originM) value * 1000.0];
    if (parent == null) {
      return Ok(DrawingSectionViewInput(header:,
        normal:,
        offsetMm: state.offsetMm,
        flipped: state.flipped,
        cutPointMm:));
    }
    final point = state.planePointM().scale(1000.0);
    final lookX = kept.dot(parent.right);
    final lookY = kept.dot(parent.up);
    final atX = point.dot(parent.right);
    final atY = point.dot(parent.up);
    final alongX = -lookY;
    final alongY = lookX;
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    final bounds = state.boundsM;
    if (bounds.length >= 6) {
      for (index in 0...8) {
        final corner = Vec3(bounds[(index & 1) == 0 ? 0 : 3], bounds[(index & 2) == 0 ? 1 : 4],
          bounds[(index & 4) == 0 ? 2 : 5]).scale(1000.0);
        final s = (corner.dot(parent.right) - atX) * alongX + (corner.dot(parent.up) - atY) * alongY;
        low = Math.min(low, s);
        high = Math.max(high, s);
      }
    }
    if (!(high - low > 1e-3)) {
      low = -50.0;
      high = 50.0;
    }
    return Ok(DrawingSectionViewInput(header:,
      sourceView: parent.id,
      x1: atX + alongX * low,
      y1: atY + alongY * low,
      x2: atX + alongX * high,
      y2: atY + alongY * high,
      lookX:,
      lookY:,
      normal:,
      offsetMm: state.offsetMm,
      flipped: state.flipped,
      cutPointMm:));
  }
}
