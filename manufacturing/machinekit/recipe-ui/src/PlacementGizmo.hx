package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSceneSurface;
import app.core.drawing.DrawingSurface;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import cadkit.modeling.Plane;
import cadkit.scene.CadSceneGeometry;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import machinekit.authoring.OuterFaces;
import machinekit.authoring.OuterFaces.OuterPlane;
import machinekit.authoring.RecipeDocument;
import nativekit.scene.SceneView;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** Live drag and readout state rendered by `PlacementGizmo.paint`. */
typedef PlacementPaintState = {
  final active:Int;
  final value:Float;
  final input:String;
  final step:Float;
  final target:Null<PlacementSnap>;
  final gap:Bool;
  final valid:Bool;
  final persistent:Bool;
}

/** World or parent-frame axes and a rotation ring about their Z. Geometry and picking share the same projection. */
class PlacementGizmo {
  public static final axes:ReadonlyArray<String> = ["x", "y", "z", "yaw"];
  final travel:Null<Array<Float>>;
  /** The parent frame's X, Y and Z in world space, or null for world axes. */
  final basis:Null<Array<Array<Float>>>;
  final center:Null<PerspectiveScreenPoint>;
  final tips:Map<Int, PerspectiveScreenPoint> = [];
  final ring:Array<PerspectiveScreenPoint> = [];

  public function new(final camera:PerspectiveCamera, final width:Float, final height:Float,
      public final origin:Array<Float>, enabled:Array<Bool>,
      ?travel:Array<Float>, ?frame:Plane) {
    this.travel = travel;
    basis = frame == null ? null : [for (v in [frame.xDirection, frame.yDirection, frame.normal]) [v.x, v.y, v.z]];
    final matrix = camera.viewProjection(width / Math.max(1, height));
    function point(x:Float, y:Float, z:Float) return camera.projectWithMatrix(matrix, origin[0] + x, origin[1] + y,
      origin[2] + z, width, height);
    final at = point(0, 0, 0);
    center = at;
    if (at == null) return;
    final eye = camera.eyePosition();
    final back = camera.viewDirection();
    var depth = 0.0;
    for (i in 0...3) depth += (eye[i] - origin[i]) * back[i];
    final scale = camera.pixelSizeAt(camera.orthographic ? camera.distance : depth, height);
    final size = 108 * scale;
    for (i in 0...3) {
      if (enabled[i]) {
        final v = direction(i);
        final length = size / Math.sqrt(dot(v, v));
        final tip = point(v[0] * length, v[1] * length, v[2] * length);
        if (tip != null && distance(tip.x, tip.y, at, at) > 26) tips.set(i, tip);
      }
    }
    final u = unit(0);
    final v = unit(1);
    final n = unit(2);
    final facing = camera.orthographic ? dot(back, n) : dot([for (i in 0...3) eye[i] - origin[i]], n) / depth;
    if (enabled[3] && Math.abs(facing) > 0.08) {
      for (i in 0...65) {
        final angle = i * Math.PI / 32;
        final a = 68 * scale * Math.cos(angle);
        final b = 68 * scale * Math.sin(angle);
        final p = point(a * u[0] + b * v[0], a * u[1] + b * v[1], a * u[2] + b * v[2]);
        if (p == null) {
          ring.truncate(0);
          break;
        }
        ring.push(p);
      }
    }
  }

  static function distance(x:Float, y:Float, a:PerspectiveScreenPoint, b:PerspectiveScreenPoint):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.min(1, Math.max(0, ((x - a.x) * dx + (y - a.y) * dy) / Math.max(0.00001, dx * dx + dy * dy)));
    final u = x - a.x - t * dx;
    final v = y - a.y - t * dy;
    return Math.sqrt(u * u + v * v);
  }

  public function hit(x:Float, y:Float):Int {
    final at = center;
    if (at == null || distance(x, y, at, at) < 10) return -1;
    var best = 9.0;
    var axis = -1;
    for (i => tip in tips) {
      final d = distance(x, y, at, tip);
      if (d < best) {
        best = d;
        axis = i;
      }
    }
    for (i in 1...ring.length) {
      if (distance(x, y, ring[i - 1], ring[i]) < best) return 3;
    }
    return axis;
  }

  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  function unit(axis:Int):Array<Float> {
    final frame = basis;
    return frame == null ? [for (i in 0...3) i == axis ? 1.0 : 0.0] : frame[axis];
  }

  /** World displacement per unit of translation. A mate leaves only its travel arrow enabled. */
  public function direction(axis:Int):Array<Float> return travel ?? unit(axis);

  /** The axis that yaw turns about. */
  public function yawAxis():Array<Float> return unit(2);

  /** Closest point of the pointer ray on an axis, or polar angle on the yaw plane. */
  public function coordinate(axis:Int, x:Float, y:Float):Null<Float> {
    final ray = camera.screenRay(x, y, width, height);
    final o = [ray.originX - origin[0], ray.originY - origin[1], ray.originZ - origin[2]];
    final d = [ray.directionX, ray.directionY, ray.directionZ];
    if (axis == 3) {
      final n = unit(2);
      final slope = dot(d, n);
      if (Math.abs(slope) < 0.000001) return null;
      final along = -dot(o, n) / slope;
      if (along < 0) return null;
      final p = [for (i in 0...3) o[i] + d[i] * along];
      return Math.atan2(dot(p, unit(1)), dot(p, unit(0))) * 180 / Math.PI;
    }
    final v = direction(axis);
    final projection = dot(d, v);
    final squared = dot(v, v);
    final denom = squared - projection * projection;
    if (denom < 0.0001 * squared) return null;
    return 1000 * (dot(o, v) - projection * dot(o, d)) / denom;
  }

  public function snap(scene:RecipeSceneSurface, moving:Null<String>, x:Float, y:Float,
      faceOnly:Bool = false):Null<PlacementSnap>
    return PlacementSnap.pick(scene, camera, {
      width: width,
      height: height,
      moving: moving,
      x: x,
      y: y,
      faceOnly: faceOnly
    });

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, surface:DrawingSurface,
      state:PlacementPaintState):Void {
    final active = state.active;
    final value = state.value;
    final input = state.input;
    final step = state.step;
    final target = state.target;
    final gap = state.gap;
    final valid = state.valid;
    final persistent = state.persistent;
    final at = center;
    if (at == null) return;
    final colors = [
      Color.rgba(0.84, 0.17, 0.19, 1),
      Color.rgba(0.03, 0.55, 0.31, 1),
      Color.rgba(0.1, 0.37, 0.91, 1),
      Color.rgba(0.48, 0.24, 0.78, 1)
    ];
    final white = Color.rgba(1, 1, 1, 1);
    final ink = Color.rgba(0.07, 0.12, 0.21, 1);
    function stroke(path:PathBuilder, i:Int) {
      final line = path.build();
      canvas.strokeTransient(line, colors[i], active == i ? 5 : 3);
    }
    if (ring.length > 0) {
      final path = PathBuilder();
      path.moveTo(ring[0].x, ring[0].y);
      for (i in 1...ring.length) path.lineTo(ring[i].x, ring[i].y);
      stroke(path, 3);
    }
    for (i => tip in tips) {
      final dx = tip.x - at.x;
      final dy = tip.y - at.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      final u = dx / length;
      final v = dy / length;
      final x = tip.x - 13 * u;
      final y = tip.y - 13 * v;
      stroke(PathBuilder().moveTo(at.x, at.y).lineTo(x, y), i);
      canvas.fillTransient(PathBuilder().moveTo(tip.x, tip.y).lineTo(x - 6 * v, y + 6 * u).lineTo(x + 6 * v,
        y - 6 * u).close().build(), colors[i]);
      surface.label(canvas, fonts, axes[i].toUpperCase(), {
        cx: tip.x + 12 * u,
        cy: tip.y + 12 * v,
        max: 22,
        color: ink,
        size: 13
      });
    }
    canvas.fillRoundedRect(Rect(at.x - 5, at.y - 5, 10, 10), 5, ink);
    canvas.fillRoundedRect(Rect(at.x - 3, at.y - 3, 6, 6), 3, white);
    if (active >= 0) {
      final x = Math.max(105, Math.min(width - 105, at.x));
      final y = Math.max(20, Math.min(height - 20, at.y + 86));
      final unit = active == 3 ? "°" : " mm";
      final amount = input == "" ? "" + value : input + "|";
      if (target != null) {
        final accent = Color.rgba(0.0, 0.55, 0.64, 1);
        canvas.strokeTransient(PathBuilder().moveTo(at.x, at.y).lineTo(target.x, target.y).build(), accent, 1.5);
        canvas.fillRoundedRect(Rect(target.x - 7, target.y - 7, 14, 14), 7, white);
        canvas.fillRoundedRect(Rect(target.x - 5, target.y - 5, 10, 10), 5, accent);
      }
      final suffix = if (gap) "" else if (target != null) " · " + target.kind else if (input == ""
        && step > 0) " · Snap " + step + unit else "";
      canvas.fillRoundedRect(Rect(x - 102, y - 13, 204, 26), 6, ink);
      final label = if (!gap) axes[active].toUpperCase() + " " + amount + unit + suffix else if (!valid)
        (if (input != "" && target != null) "Check gap or face" else "Pick parallel outer face")
        else (if (persistent) "Mate · " else "Gap ") + (if (input == "") "0" else input + "|") + " mm";
      surface.label(canvas, fonts, label, {
        cx: x,
        cy: y,
        max: 198,
        color: input == "" ? white : Color.rgba(0.55, 0.87, 1, 1),
        size: 13
      });
    }
  }
}

/** Viewport bounds, pointer position, and filter options for a placement snap pick. */
typedef PlacementPickRequest = {
  final width:Float;
  final height:Float;
  final x:Float;
  final y:Float;
  ?moving:String,
  ?faceOnly:Bool
}

/** A visible target on a different occurrence. World coordinates use scene metres. */
class PlacementSnap {
  function new(public final objectId:String, public final face:Int, public final kind:String,
      public final point:Array<Float>, public final x:Float, public final y:Float) {}

  /** Pick through the moving mesh without changing visibility or selection in the document. */
  public static function pick(scene:RecipeSceneSurface, camera:PerspectiveCamera,
      request:PlacementPickRequest):Null<PlacementSnap> {
    final width = request.width;
    final height = request.height;
    final moving = request.moving;
    final x = request.x;
    final y = request.y;
    final faceOnly = request.faceOnly ?? false;
    if (x < 0 || y < 0 || x >= width || y >= height) return null;
    final matrix = camera.viewProjection(width / height);
    final view = SceneView().setViewProjection(matrix);
    // A pending insertion is drawn as an overlay and has no mesh to hide.
    if (moving != null) {
      final node = scene.objectNode(moving);
      if (node == null) return null;
      view.setVisibility(node, false);
      for (part in scene.runtimePartNodes(moving)) view.setVisibility(part, false);
    }
    final ray = camera.screenRay(x, y, width, height);
    // Parallel camera rays have no angular separation. Use the same pixel footprint at target depth.
    final tolerance = faceOnly ? 0.0 : 6 * camera.pixelSizeAt(1, height);
    final hit = scene.pickHitRayWithView(view, ray, tolerance);
    final item = scene.sceneObject(hit.id);
    if (item == null || hit.id == moving || !scene.isVisible(hit.id)) return null;
    final center = camera.projectWithMatrix(matrix, item.x, item.y, item.z, width, height);
    if (!faceOnly && center != null) {
      final dx = center.x - x;
      final dy = center.y - y;
      if (dx * dx + dy * dy <= 81) {
        return PlacementSnap(hit.id, -1, "Centre", [item.x, item.y, item.z], center.x,
          center.y);
      }
    }
    final at = camera.projectWithMatrix(matrix, hit.x, hit.y, hit.z, width, height);
    if (at == null) return null;
    return PlacementSnap(hit.id, hit.face, hit.edge ? "Edge" : "Face", [hit.x, hit.y, hit.z], at.x, at.y);
  }
}

/** One gesture, one immutable projection. All distances are in CadKit millimetres. */
class FaceAlignment {
  final planes:Map<String, Null<OuterPlane>> = [];
  final supports:Map<Int, Null<Float>> = [];

  public function new(final view:RecipeProjection, final moving:String, final axis:Int, ?draft:PartInsertion,
      initial:Float = 0.0) {
    // Freeze both opposing planes at drag start, even when switching modes mid-drag.
    if (draft != null) {
      for (side in [-1, 1]) {
        final local = draft.support(axis, -side);
        supports.set(side, local == null ? null : initial + local);
      }
    }
  }

  public private(set) var parent:Null<String>;
  public private(set) var sign:Int = 0;

  public function translation(target:PlacementSnap, gap:Float):Null<Float> {
    if (view.isClosed() || gap < 0 || !Math.isFinite(gap) || target.face < 0) return null;
    final block = view.source.document.roots[0].children.find(b -> b.id != null
      && RecipeScene.objectId(b.id) == target.objectId);
    final id = block?.id;
    if (id == null || id == moving) return null;
    final key = id + ":" + target.face;
    if (!planes.exists(key)) planes.set(key, OuterFaces.at(view.shape(id), target.face, axis));
    final fixed = planes.get(key);
    if (fixed == null) return null;
    parent = id;
    sign = fixed.sign;
    if (!supports.exists(sign)) supports.set(sign, OuterFaces.support(view.shape(moving), axis, -sign));
    final from = supports.get(sign);
    return from == null ? null : fixed.position - from + fixed.sign * gap;
  }
}

/** The displayed motion is cheap. Only a settled dependent group needs the full recipe edit. */
typedef PlacementPreview = {
  final base:RecipeDocument;
  final id:String;
  final center:Array<Float>;
  final motion:Transform3;
  final value:Float;
  final proposal:() -> std.Result<RecipeDocument, String>;
}

/** Relative motion from a placement edit in recipe coordinates (world millimetres). */
class PlacementMotion {
  /** A tilted bore travels more than one millimetre per millimetre of its independent coordinate. */
  public static function slide(direction:Array<Float>, change:Float):Transform3 {
    final delta = Vec3.fromArray(direction).scale(change);
    return Transform3.fromTranslation(delta.x, delta.y, delta.z);
  }

  /** Rotate about the authored joint line, or about world Z through the placement origin for yaw. */
  public static function turn(origin:Array<Float>, degrees:Float, ?direction:Array<Float>):Transform3 {
    final pivot = Vec3.fromArray(origin);
    final rotation = Quat.fromAxisAngle(direction == null ? Vec3.unitZ() : Vec3.fromArray(direction),
      degrees * Math.PI / 180);
    return Transform3.from(pivot.sub(rotation.rotate(pivot)), rotation);
  }

  /** The viewport overrides the mesh centre in metres and rotates the already placed mesh. */
  public static function preview(id:String, center:Array<Float>,
      motion:Transform3):SimulationPoseVisual {
    final visual = motion.scaled(CadSceneGeometry.METRES_PER_MILLIMETRE);
    return {
      id: RecipeScene.objectId(id),
      position: visual.transformPointVec(Vec3.fromArray(center)).toArray(),
      rotation: visual.rotationArray()
    };
  }
}
