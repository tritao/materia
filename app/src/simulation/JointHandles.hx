package app.simulation;

import app.core.drawing.DrawingSurface;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import app.project.ProjectDocumentSession;
import app.recipe.PlacementMotion;
import app.recipe.PlacementMotion.PlacementPreview;
import app.recipe.RecipeProject;
import app.recipe.RecipeProject.RecipeProjection;
import cadkit.modeling.AssemblyState;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.UiKey;
import machinekit.authoring.JointControls;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyFrames;

/** The joint's line in world metres, taken from the published assembly. */
private typedef JointAxis = {
  var point:Array<Float>;
  var direction:Array<Float>;
}

private typedef JointDragSpec = {
  final base:RecipeDocument;
  final joint:JointControl;
  final camera:PerspectiveCamera;
  final width:Float;
  final height:Float;
  final x:Float;
  final y:Float;
  final axis:JointAxis;
  final start:Float;
  final center:Array<Float>;
}

private class JointDrag {
  public final base:RecipeDocument;
  public final joint:JointControl;
  public final camera:PerspectiveCamera;
  public final width:Float;
  public final height:Float;
  public final x:Float;
  public final y:Float;
  public final axis:JointAxis;
  public final start:Float;
  public final center:Array<Float>;
  public var pointerDelta:Float = 0.0;
  public var step:Float = 0.0;
  public var input:String = "";
  public var value:Float;
  public var dx:Float = 0.0;
  public var dy:Float = 0.0;

  public function new(spec:JointDragSpec) {
    base = spec.base;
    joint = spec.joint;
    camera = spec.camera;
    width = spec.width;
    height = spec.height;
    x = spec.x;
    y = spec.y;
    axis = spec.axis;
    start = spec.start;
    center = spec.center;
    value = spec.joint.value;
  }
}

/**
 * Viewport handle of a prismatic or revolute joint: an arrow along its line or a ring about it. A drag previews
 * the part, stays inside the authored limits and writes one source edit on release. `RecipeHandles` owns it.
 */
class JointHandles implements std.Disposable {
  static inline final arrowPixels = 90.0;
  static inline final ringPixels = 68.0;

  final surface = DrawingSurface();
  var drag:Null<JointDrag>;
  /** Painting asks for the axis every frame, and reading it copies the published definition. */
  var cached:Null<{view:RecipeProjection, joint:String, axis:Null<JointAxis>}>;

  public function new(final session:ProjectDocumentSession, final project:RecipeProject,
      final preview:(Null<PlacementPreview>) -> Void) {}

  public function dragging():Bool return drag != null;

  public function key():String return drag == null ? "" : drag.value + ":" + drag.input + ":" + drag.step;

  /** The joint of the selected part, when its coordinate is not driven by an expression. */
  function selected():Null<JointControl> {
    final scene = session.scene;
    if (!session.canSaveAssembly() || session.mechanical != project || !scene.isVisible(scene.selectedId)) return null;
    final id = project.current.memberOf(scene.selectedId);
    if (id == null) return null;
    final source = project.current.source;
    final joint = JointControls.forChild(source, id);
    return joint != null && JointControls.editableValue(source, joint) ? joint : null;
  }

  function axisOf(joint:JointControl):Null<JointAxis> {
    final known = cached;
    if (known != null && known.view == project.current && known.joint == joint.id) return known.axis;
    final axis = publishedAxis(joint);
    cached = {view: project.current, joint: joint.id, axis: axis};
    return axis;
  }

  function publishedAxis(joint:JointControl):Null<JointAxis> {
    final view = project.current.assembly;
    if (view == null) return null;
    final definition = view.definition();
    final published = definition.joints.find(candidate -> candidate.id == joint.id);
    if (published == null) return null;
    final component = definition.occurrences.find(occurrence -> occurrence.id == published.parent);
    if (component == null) return null;
    for (owner in definition.definitions) {
      if (owner.id == component.definition) {
        for (connector in owner.connectors) {
          if (connector.name == published.parentConnector) {
            final frame = AssemblyFrames.compose(AssemblyState(definition,
              view.state()).worldPose(published.parent),
              connector.frame);
            final z = AssemblyFrames.transformVector(frame, 0, 0, 1);
            return {point: [frame.x / 1000, frame.y / 1000, frame.z / 1000], direction: [z.x, z.y, z.z]};
          }
        }
      }
    }
    return null;
  }

  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

  /** The point of the line nearest `near`, moved `along` metres. */
  static function onLine(axis:JointAxis, near:Array<Float>, along:Float = 0):Array<Float> {
    final t = dot([for (i in 0...3) near[i] - axis.point[i]], axis.direction) + along;
    return [for (i in 0...3) axis.point[i] + axis.direction[i] * t];
  }

  static function screen(camera:PerspectiveCamera, width:Float, height:Float,
      p:Array<Float>):Null<PerspectiveScreenPoint> return camera.project(p[0], p[1], p[2], width, height);

  static function pixel(camera:PerspectiveCamera, height:Float, at:Array<Float>):Float {
    final eye = camera.eyePosition();
    final back = camera.viewDirection();
    var depth = 0.0;
    for (i in 0...3) depth += (eye[i] - at[i]) * back[i];
    return camera.pixelSizeAt(camera.orthographic ? camera.distance : depth, height);
  }

  /** The handle's screen polyline: a segment along the line for a slide, a circle about it for a turn. */
  static function outline(joint:JointControl, axis:JointAxis, center:Array<Float>, camera:PerspectiveCamera,
      width:Float, height:Float):Array<PerspectiveScreenPoint> {
    final anchor = onLine(axis, center);
    final scale = pixel(camera, height, anchor);
    final points:Array<PerspectiveScreenPoint> = [];
    function add(p:Array<Float>):Void {
      final at = screen(camera, width, height, p);
      if (at != null) points.push(at);
    }
    if (joint.prismatic) {
      for (end in [-1, 1]) add(onLine(axis, center, end * arrowPixels * scale));
    }
    else {
      final d = axis.direction;
      // An edge-on ring has no usable angle.
      if (Math.abs(dot(d, camera.viewDirection())) < 0.08) return points;
      final side = cross(d, Math.abs(d[2]) < 0.9 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0]);
      final length = Math.sqrt(dot(side, side));
      final u = [for (value in side) value / length];
      final v = cross(d, u);
      for (i in 0...65) {
        final angle = i * Math.PI / 32;
        add([for (k in 0...3) anchor[k]
          + ringPixels * scale * (u[k] * Math.cos(angle) + v[k] * Math.sin(angle))]);
      }
    }
    return points;
  }

  static function distance(x:Float, y:Float, a:PerspectiveScreenPoint, b:PerspectiveScreenPoint):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.min(1, Math.max(0, ((x - a.x) * dx + (y - a.y) * dy) / Math.max(0.00001, dx * dx + dy * dy)));
    final u = x - a.x - t * dx;
    final v = y - a.y - t * dy;
    return Math.sqrt(u * u + v * v);
  }

  /** Millimetres along the line, or degrees about it, under the pointer. */
  static function coordinate(joint:JointControl, axis:JointAxis, center:Array<Float>,
    pointer:{final camera:PerspectiveCamera;
  final width:Float;
  final height:Float;
  final x:Float;
  final y:Float;
  }):Null<Float> {
    final ray = pointer.camera.screenRay(pointer.x, pointer.y, pointer.width, pointer.height);
    final origin = [ray.originX, ray.originY, ray.originZ];
    final toward = [ray.directionX, ray.directionY, ray.directionZ];
    final d = axis.direction;
    final anchor = onLine(axis, center);
    final offset = [for (i in 0...3) origin[i] - anchor[i]];
    final slope = dot(d, toward);
    if (joint.prismatic) {
      final denominator = 1 - slope * slope;
      return denominator < 0.0001 ? null : 1000 * (dot(offset, d) - slope * dot(offset, toward)) / denominator;
    }
    if (Math.abs(slope) < 0.08) return null;
    final t = -dot(offset, d) / slope;
    final hit = [for (i in 0...3) offset[i] + toward[i] * t];
    final side = cross(d, Math.abs(d[2]) < 0.9 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0]);
    final length = Math.sqrt(dot(side, side));
    final u = [for (value in side) value / length];
    final v = cross(d, u);
    return Math.atan2(dot(hit, v), dot(hit, u)) * 180 / Math.PI;
  }

  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool {
    final joint = selected();
    final item = session.scene.object(session.scene.selectedId);
    if (drag != null || joint == null || item == null) return false;
    final axis = axisOf(joint);
    if (axis == null) return false;
    final center = [item.x, item.y, item.z];
    final points = outline(joint, axis, center, camera, width, height);
    var hit = false;
    for (i in 1...points.length) {
      if (distance(x, y, points[i - 1], points[i]) < 9) hit = true;
    }
    if (!hit) return false;
    final start = coordinate(joint, axis, center, {camera: camera, width: width, height: height, x: x, y: y});
    if (start == null) return false;
    drag = JointDrag({
      base: project.current.source,
      joint: joint,
      camera: camera,
      width: width,
      height: height,
      x: x,
      y: y,
      axis: axis,
      start: start,
      center: center
    });
    return true;
  }

  /** False once the source or selection has changed under the drag, which is then dropped without an edit. */
  function live(active:JointDrag):Bool {
    if (active.base == project.current.source && selected()?.id == active.joint.id) return true;
    finish(false);
    return false;
  }

  public function move(dx:Float, dy:Float):Void {
    final active = drag;
    if (active == null || !live(active)) return;
    final next = coordinate(active.joint, active.axis, active.center, {
      camera: active.camera,
      width: active.width,
      height: active.height,
      x: active.x + dx,
      y: active.y + dy
    });
    if (next == null) return;
    var delta = next - active.start;
    if (!active.joint.prismatic) delta += 360 * Math.round((active.pointerDelta - delta) / 360);
    active.dx = dx;
    active.dy = dy;
    active.pointerDelta = delta;
    update(active);
  }

  public function snapTo(stepMetres:Float):Void {
    final active = drag;
    if (active == null) return;
    final step = if (stepMetres <= 0) 0.0 else if (active.joint.prismatic) stepMetres * 1000 else 15.0;
    if (step == active.step) return;
    active.step = step;
    update(active);
  }

  public function typeValue(key:UiKey):Bool {
    final active = drag;
    if (active == null) return false;
    final next = DraftInput.decimal(active.input, key);
    if (next == null) return false;
    active.input = next;
    update(active);
    return true;
  }

  static function typed(text:String):Float return text.endsWith(".") ? Math.NaN : Float.parse(text).unwrapOr(Math.NaN);

  /** A typed value outside the limits is refused rather than clamped. */
  public function canAccept():Bool {
    final active = drag;
    if (active == null) return false;
    if (active.input == "") return true;
    final value = typed(active.input);
    return Math.isFinite(value) && JointControls.within(active.joint, value);
  }

  function update(active:JointDrag):Void {
    final initial = active.joint.value;
    var target = initial;
    if (active.input != "") {
      if (!canAccept()) return;
      target = typed(active.input);
    } else if (active.pointerDelta != 0) {
      target = JointControls.clamp(active.joint,
        active.step > 0 ? Math.round((initial + active.pointerDelta) / active.step) * active.step
        : initial + active.pointerDelta.roundTo(1));
    }
    if (target == active.value) return;
    active.value = target;
    final direction = active.axis.direction;
    final change = target - initial;
    final motion = active.joint.prismatic ? PlacementMotion.slide(direction, change)
      : PlacementMotion.turn([for (v in active.axis.point) v * 1000], change, direction);
    preview({
      base: active.base,
      id: active.joint.mate.child,
      center: active.center,
      motion: motion,
      value: target,
      proposal: () -> JointControls.setValue(active.base, active.joint, target)
    });
  }

  public function finish(commit:Bool):Void {
    final active = drag;
    if (active == null) return;
    final valid = canAccept();
    drag = null;
    preview(null);
    if (!commit || !valid || active.base != project.current.source || selected()?.id != active.joint.id
      || active.value == active.joint.value) {
      return;
    }
    switch project.apply(active.base, JointControls.setValue(active.base, active.joint, active.value)) {
      case Err(reason): session.placementError = reason;
      case Ok(_): session.placementError = null;
    }
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    surface.beginPaint();
    final active = drag;
    final joint = active == null ? selected() : active.joint;
    final item = session.scene.object(session.scene.selectedId);
    if (joint == null || item == null) return;
    final axis = active == null ? axisOf(joint) : active.axis;
    if (axis == null) return;
    // Keep the handle where the drag started; only the part preview and the value move.
    final center = active == null ? [item.x, item.y, item.z] : active.center;
    final points = outline(joint, axis, center, camera, width, height);
    if (points.length < 2) return;
    final color = Color.rgba(0.9, 0.45, 0.05, 1);
    final path = PathBuilder();
    path.moveTo(points[0].x, points[0].y);
    for (i in 1...points.length) path.lineTo(points[i].x, points[i].y);
    canvas.strokeTransient(path.build(), color, active == null ? 3 : 5);
    if (joint.prismatic) {
      for (end in points)
        canvas.fillRoundedRect(haxeon.ui.Rect(end.x - 5, end.y - 5, 10, 10), 5, color);
    }
    final anchor = screen(camera, width, height, onLine(axis, center));
    if (anchor == null) return;
    final unit = joint.prismatic ? " mm" : "°";
    final amount = if (active == null) "" + joint.value else if (active.input == "") "" + active.value else active.input
      + "|";
    final range = if (joint.lower == null && joint.upper == null) "" else " ["
      + (if (joint.lower == null) "…" else "" + joint.lower) + ", "
      + (if (joint.upper == null) "…" else "" + joint.upper) + "]";
    final x = Math.max(105, Math.min(width - 105, anchor.x));
    final y = Math.max(20, Math.min(height - 20, anchor.y + 86));
    canvas.fillRoundedRect(haxeon.ui.Rect(x - 102, y - 13, 204, 26), 6, Color.rgba(0.07, 0.12, 0.21, 1));
    surface.label(canvas, fonts, amount + unit + range, {
      cx: x,
      cy: y,
      max: 198,
      color: Color.rgba(1, 1, 1, 1),
      size: 13
    });
  }

  public function dispose():Void {
    finish(false);
    surface.dispose();
  }
}
