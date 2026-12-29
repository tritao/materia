package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.ui.DraftInput;
import app.core.ui.DraftInput.VcbCommand;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.ui.PartMoveCopyDraft.CopyArray;
import materia.cad.ui.PartMoveCopyDraft.VcbKeys;
import haxeon.ui.core.UiKey;
import materia.sim.blueprint.ui.BlueprintPatternDraft.PatternKindOption;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;

/** What a copy gesture knows about its source and surroundings when it starts, in world metres. */
typedef MoveCopyFrame = {
  final grab:Vec3;
  /** World bounds of the source, whose faces snap flush to `snaps`. */
  final low:Vec3;
  final high:Vec3;
  /** Point the rotation axis passes through. */
  final center:Vec3;
  /** Vertices, midpoints and edges of every other component. */
  final snaps:Array<SnapFeature>;
  /** Unit of a typed distance that names none. */
  final lengthUnit:String;
}

/** The cursor ray of one pointer move. `direction` is a unit vector; `tolerance` is the snap radius in metres. */
struct MoveCopyRay {
  public final origin:Vec3;
  public final direction:Vec3;
  public final tolerance:Float;
}

/** The quick bar's Copy toggle: while it is set, a plain drag copies instead of moving. */
class BlueprintCopyMode implements ViewportToolHandle {
  public static inline final ID:String = "materia.sim.blueprint-copy";
  static inline final CUE:String = "Drag a component to copy it";
  static final SCENE_KEY = ExtensionKey<BlueprintCopyMode>("materia.sim.blueprint-copy-mode",
    raw -> raw as? BlueprintCopyMode);

  public function new(public final rotate:Bool, final scene:SceneSurface) {}

  public static function active(scene:SceneSurface):Null<BlueprintCopyMode> return scene.extensions.get(SCENE_KEY);

  public static function enable(scene:SceneSurface, rotate:Bool = false):Void {
    final mode = BlueprintCopyMode(rotate, scene);
    ActiveViewportTool.of(scene).activate(mode);
    scene.extensions.set(SCENE_KEY, mode);
  }

  public static function disable(scene:SceneSurface):Bool return scene.extensions.remove(SCENE_KEY);

  public function id():String return ID;

  public function isActive():Bool return active(scene) == this;

  /** The pattern a copy gesture left open goes with the tool. */
  public function deactivate(_commit:Bool):Void {
    _ = BlueprintPatternDraft.cancel(scene);
    _ = disable(scene);
  }

  public function statusSummary():Null<String> return CUE;
}

/**
 * State of one Move-Copy gesture: the dragged distance or angle, the axis it follows, and the VCB entry typed over it.
 * It only computes; `applyTo` hands the result to the `BlueprintPatternDraft` that previews and commits it.
 */
class BlueprintMoveCopyController {
  static inline final MM_PER_METRE:Float = 1000.0;
  /** Resolution of a drag without grid snap: 0.1 mm or 0.1°. */
  static inline final FREE_STEP_MM:Float = 0.1;
  static inline final FREE_STEP_DEG:Float = 0.1;
  static inline final SNAP_STEP_DEG:Float = 5.0;
  static inline final EPSILON:Float = 1e-6;

  /** World axis followed or turned about: 0 = red X, 1 = green Y, 2 = blue Z. */
  public private(set) var axisIndex:Int;
  public private(set) var axisLocked:Bool;
  /** Signed distance (mm) or angle (degrees) from the source to its first copy, or the span `/N` divides. */
  public private(set) var measure:Float = 0.0;
  public private(set) var text:String = "";
  /** Cue for the last pointer move; null once a value is typed. */
  public private(set) var inference:Null<InferenceResult> = null;

  final keys = VcbKeys();
  /** The measure to return to when typed text is deleted. */
  var dragged:Float = 0.0;
  var gridStepM:Float = 0.0;

  public function new(final frame:MoveCopyFrame, public private(set) var rotate:Bool = false, ?rotationAxis:Int) {
    axisIndex = if (rotationAxis != null) rotationAxis else if (rotate) 2 else 0;
    axisLocked = rotationAxis != null;
  }

  public function snapTo(stepMetres:Float):Void {
    keys.snapped(stepMetres);
    gridStepM = stepMetres;
  }

  /** Follow the pointer. A typed entry holds until it is deleted. */
  public function drag(ray:MoveCopyRay):Void {
    if (text != "") return;
    if (rotate) turn(ray);
    else slide(ray);
    dragged = measure;
  }

  function slide(ray:MoveCopyRay):Void {
    if (!axisLocked) {
      // With an unbounded tolerance the nearest world axis through the grabbed point always wins.
      final nearest = SpatialInference3D.resolvePoint(ray.origin, ray.direction, frame.grab, None, [],
        Math.POSITIVE_INFINITY);
      switch nearest.kind {
        case AxisX: axisIndex = 0;
        case AxisY: axisIndex = 1;
        case AxisZ: axisIndex = 2;
        default:
      }
    }
    final axis = SpatialInference3D.worldAxis(axisIndex);
    final step = gridStepM > 0.0 ? gridStepM : FREE_STEP_MM / MM_PER_METRE;
    final free = SpatialInference3D.projectDragAlongAxis(frame.grab, axis, ray.origin, ray.direction, [], 0.0, step);
    final flush = flushDrag(ray, axis, free.value);
    if (flush != null) {
      inference = flush.cue;
      measure = (flush.value * MM_PER_METRE).roundTo(6);
      return;
    }
    final kind = SpatialInference3D.axisKind(axisIndex);
    inference = InferenceResult(free.point, kind, frame.grab, free.point, SpatialInference3D.labelFor(kind),
      SpatialInference3D.colorFor(kind));
    measure = (free.value * MM_PER_METRE).roundTo(6);
  }

  /** Bring a face or the middle of the source level with the hovered feature, whichever needs least adjustment. */
  function flushDrag(ray:MoveCopyRay, axis:Vec3, free:Float):Null<{value:Float, cue:InferenceResult}> {
    // An edge running along the axis has no single height to be flush with.
    final features = frame.snaps.filter(feature -> switch feature {
      case EdgeSegment(a, b): Math.abs(b.sub(a).normalized().dot(axis)) < 1e-3;
      default: true;
    });
    final low = frame.low.dot(axis);
    final high = frame.high.dot(axis);
    final grab = frame.grab.dot(axis);
    var best:Null<{value:Float, cue:InferenceResult}> = null;
    for (level in [low, high, (low + high) * 0.5]) {
      final from = frame.grab.add(axis.scale(level - grab));
      final hit = SpatialInference3D.projectDragAlongAxis(from, axis, ray.origin, ray.direction, features,
        ray.tolerance);
      if (hit.kind != FlushHeight) return null;
      if (Math.abs(hit.value) * MM_PER_METRE < EPSILON) continue;
      if (best == null || Math.abs(hit.value - free) < Math.abs(best.value - free)) {
        best = {value: hit.value, cue: ViewportInferenceOverlay.fromDrag(hit)};
      }
    }
    return best;
  }

  function turn(ray:MoveCopyRay):Void {
    final axis = SpatialInference3D.worldAxis(axisIndex);
    final at = SpatialInference3D.rayPlane(ray.origin, ray.direction, frame.grab, axis);
    if (at == null) return;
    final center = frame.center.add(axis.scale(frame.grab.sub(frame.center).dot(axis)));
    final from = frame.grab.sub(center);
    final to = at.sub(center);
    if (from.length() < EPSILON || to.length() < EPSILON) return;
    final angle = Math.atan2(axis.dot(from.cross(to)), from.dot(to)) * 180.0 / Math.PI;
    // Continue past half a turn instead of jumping to the other side.
    final change = angle - measure;
    final whole = measure + change - 360.0 * Math.fround(change / 360.0);
    final step = gridStepM > 0.0 ? SNAP_STEP_DEG : FREE_STEP_DEG;
    measure = Math.max(-360.0, Math.min(360.0, Math.fround(whole / step) * step)).roundTo(6);
    final kind = SpatialInference3D.axisKind(axisIndex);
    inference = InferenceResult(at, kind, center, at, SpatialInference3D.labelFor(kind),
      SpatialInference3D.colorFor(kind));
  }

  /**
   * Handle a key: VCB text, an arrow that locks the red (right), green (left) or blue (up) axis or frees it again, or
   * `R` to switch between moving and turning. False for any other key.
   */
  public function type(key:UiKey):Bool {
    final axis = if (key == UiKey.Right) 0 else if (key == UiKey.Left) 1 else if (key == UiKey.Up) 2 else -1;
    if (axis >= 0) {
      axisLocked = !(axisLocked && axisIndex == axis);
      axisIndex = axis;
      inference = null;
      return true;
    }
    if (key == UiKey.R) {
      setRotate(!rotate);
      return true;
    }
    final next = keys.type(text, key);
    if (next == null) return false;
    text = next;
    if (text != "") inference = null;
    measure = typedMeasure() ?? dragged;
    return true;
  }

  public function setRotate(value:Bool):Void {
    if (rotate == value) return;
    rotate = value;
    axisIndex = value ? 2 : 0;
    axisLocked = false;
    text = "";
    dragged = 0.0;
    measure = 0.0;
    inference = null;
  }

  public function command():Null<VcbCommand> return DraftInput.parseVcb(text);

  /** A typed distance or angle, pointing the way the drag went; null while the text is a count or incomplete. */
  function typedMeasure():Null<Float> {
    final entry = command();
    if (entry == null) return null;
    final amount:Null<Float> = if (!rotate) DraftInput.vcbMillimetres(entry, frame.lengthUnit) else switch entry {
      case VcbValue(degrees, null): degrees;
      default: null;
    };
    if (amount == null) return null;
    return dragged < 0.0 ? -amount : amount;
  }

  /** Whether there is a copy to show. */
  public function ready():Bool return Math.isFinite(measure) && Math.abs(measure) >= EPSILON;

  public function isCount():Bool return CopyArray.isCount(command());

  /** Whether the text, if any, is a complete entry for this gesture. */
  public function complete():Bool return text == "" || isCount() || typedMeasure() != null;

  /** Accept a dragged or typed measure, so that the next entry can repeat or divide it. */
  public function settle():Void {
    inference = null;
    if (text == "" || typedMeasure() == null) return;
    dragged = measure;
    text = "";
  }

  /** Continue from values edited in the quick bar. False for a mirror, which has nothing to repeat. */
  public function adopt(draft:BlueprintPatternDraft):Bool {
    if (draft.kind == PatternKindOption.Mirror) return false;
    rotate = draft.kind == PatternKindOption.Circular;
    axisIndex = BlueprintPatternDraft.AXES.indexOf(draft.axis());
    axisLocked = true;
    measure = rotate ? draft.angleStepDeg ?? draft.totalAngleDeg : draft.spacingMm;
    dragged = measure;
    text = "";
    return true;
  }

  /** Show this gesture in `draft`. False when the draft refuses it, which its `message` explains. */
  public function applyTo(draft:BlueprintPatternDraft):Bool {
    final copies = CopyArray.of(command(), measure);
    draft.setKind(rotate ? PatternKindOption.Circular : PatternKindOption.Linear);
    final placed = draft.setAxis(BlueprintPatternDraft.AXES[axisIndex]) && draft.setCount(copies.count);
    if (!placed) return false;
    final spaced = if (!rotate) {
      draft.setSpacing(copies.step);
    } else {
      final center = frame.center.scale(MM_PER_METRE);
      draft.setCenter(center.x.roundTo(6), center.y.roundTo(6), center.z.roundTo(6)) && (copies.divided
        ? draft.setTotalAngle(copies.total) : draft.setAngleStep(copies.step));
    };
    if (spaced) draft.setCue(cue());
    return spaced;
  }

  /** `Copy 40.0 mm`, `5 × 40.0 mm` or `5 over 200.0 mm`. */
  public function headline():String {
    final amount = decimal(measure) + (rotate ? "°" : " mm");
    return switch command() {
      case VcbRepeat(count): '$count × $amount';
      case VcbDivide(count): '$count over $amount';
      case VcbValue(_, _) | null: "Copy " + amount;
    };
  }

  public function cue():String {
    final typing = complete() ? "" : ' · "$text"';
    final what = rotate ? "angle" : "distance";
    return '${headline()}$typing · Type $what, *N (repeat), or /N (divide)';
  }

  /** At most three decimals and at least one, so that the text does not change width as whole values pass. */
  static function decimal(value:Float):String {
    final shown = '${value.roundTo(3)}';
    return shown.contains(".") ? shown : shown + ".0";
  }
}
