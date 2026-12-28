package app.editor.viewport;

import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneCollisionPair;
import app.core.ui.ViewportAnnotations;
import app.project.SceneAssemblyDrag.FrameAssemblyDrag;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import simkit.ui.ViewportRobotAnnotations;
import simkit.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import spatialkit.Transform3;
import spatialkit.Vec3;

/**
 * Draws the line work laid over (or under) the rendered 3D scene: world axes, sheet bend lines, picked part edges, robot
 * and sensor annotations, collision pairs, and the marks of a drag or an orbit. It projects through the viewport's camera
 * and holds no view state; what is switched on is the caller's decision.
 */
class ViewportOverlays {
  /** The closest pairs drawn in the viewport; the toolbar counts all of them. */
  static inline final MAX_DRAWN_COLLISIONS:Int = 16;

  static final LINK_MARKER_COLOR = Color.rgba(0.2, 0.85, 0.55, 0.9);
  static final SENSOR_MARKER_COLOR = Color.rgba(1.0, 0.75, 0.2, 0.95);
  static final SENSOR_RAY_COLOR = Color.rgba(0.25, 0.8, 1.0, 0.22);

  // Kept between paints: a scan is hundreds of segments a frame.
  final linkMarkerPath = PathBuilder();
  final sensorMarkerPath = PathBuilder();
  final sensorRayPath = PathBuilder();

  public function new(final scene:EditorScene, final camera:PerspectiveCamera) {}

  /** The world axes through the origin, as far as the view shows them. */
  public function paintWorkplane(canvas:Canvas, gridStep:Float, width:Float, height:Float):Void {
    // The workplane is a UI overlay that extends beyond scene geometry. Its
    // projection must not inherit the scene's tightly fitted depth range.
    final projection = camera.viewProjection(width / Math.max(1.0, height),
      Math.max(0.001, camera.distance / 10000.0),
      Math.max(100.0, camera.distance * 100.0));
    final extent = visibleAxisExtent(gridStep, width, height);
    final xAxis = PathBuilder();
    if (appendWorldSegment(xAxis, projection, Vec3(-extent, 0.0, 0.0), Vec3(extent, 0.0, 0.0), width, height)) {
      canvas.strokeTransient(xAxis.build(), Color.rgba(0.72, 0.25, 0.22, 0.72), 1.5);
    }
    final yAxis = PathBuilder();
    if (appendWorldSegment(yAxis, projection, Vec3(0.0, -extent, 0.0), Vec3(0.0, extent, 0.0), width, height)) {
      canvas.strokeTransient(yAxis.build(), Color.rgba(0.18, 0.52, 0.35, 0.72), 1.5);
    }
    // Seen straight down, the Z axis is a point; a hair off it, perspective stretches it across the sketch.
    if (scene.hasActiveSketchEdit()) return;
    final zAxis = PathBuilder();
    if (appendWorldSegment(zAxis, projection, Vec3(0.0, 0.0, 0.0),
      Vec3(0.0, 0.0, Math.min(extent, Math.max(1.0, camera.distance))), width, height)) {
      canvas.strokeTransient(zAxis.build(), Color.rgba(0.22, 0.39, 0.78, 0.82), 1.5);
    }
  }

  function visibleAxisExtent(gridStep:Float, width:Float, height:Float):Float {
    final eye = camera.eyePosition();
    var extent = Math.max(gridStep * 8.0, camera.distance * 1.5);
    var hasIntersection = false;
    var hasHorizon = false;
    for (screenX in [0.0, width]) {
      for (screenY in [0.0, height]) {
        final ray = camera.screenRay(screenX, screenY, width, height);
        if (Math.abs(ray.directionZ) < 0.000001) {
          hasHorizon = true;
          continue;
        }
        final distance = -eye[2] / ray.directionZ;
        if (distance <= 0.0) {
          hasHorizon = true;
          continue;
        }
        hasIntersection = true;
        final x = eye[0] + ray.directionX * distance;
        final y = eye[1] + ray.directionY * distance;
        extent = Math.max(extent, Math.max(Math.abs(x - camera.targetX), Math.abs(y - camera.targetY)) * 1.2);
      }
    }
    if (hasIntersection && hasHorizon) extent = Math.max(extent, camera.distance * 80.0);
    return Math.min(5000.0, extent);
  }

  function appendWorldSegment(path:PathBuilder,
      projection:Transform,
      start:Vec3,
      end:Vec3,
      width:Float,
      height:Float):Bool {
    final projected = camera.projectSegmentWithMatrix(projection, {
      x0: start.x,
      y0: start.y,
      z0: start.z,
      x1: end.x,
      y1: end.y,
      z1: end.z
    }, width, height);
    if (projected == null) return false;
    path.moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y);
    return true;
  }

  /** Edge segments of `item`, as x0, y0, z0, x1, y1, z1 from its centre: the edges picked on a part. */
  public function paintPartEdges(canvas:Canvas, item:EditorSceneObject, segments:Array<Array<Float>>, width:Float,
      height:Float):Void {
    final path = PathBuilder();
    var drawn = false;
    for (p in segments) {
      final a = camera.project(item.x + p[0], item.y + p[1], item.z + p[2], width, height);
      final b = camera.project(item.x + p[3], item.y + p[4], item.z + p[5], width, height);
      if (a == null || b == null) continue;
      path.moveTo(a.x, a.y);
      path.lineTo(b.x, b.y);
      drawn = true;
    }
    if (drawn) canvas.strokeTransient(path.build(), Color.rgba(1, 0.68, 0.05, 1), 3);
  }

  /** Link frames, sensor mounts and lidar rays of `robots`; `occlusionView` hides what the scene covers, null draws all. */
  public function paintRobots(canvas:Canvas, projection:Transform, robots:Array<ViewportRobotAnnotation>,
      annotations:ViewportAnnotations, occlusionView:Null<SceneView>, width:Float, height:Float):Void {
    for (robot in robots) {
      linkMarkerPath.clear();
      sensorMarkerPath.clear();
      sensorRayPath.clear();
      var hasLinkMarkers = false;
      var hasSensorMarkers = false;
      var visibleRays = 0;
      if (annotations.linksVisible()) {
        for (link in robot.links) {
          final point = camera.projectWithMatrix(projection,
            link.position[0],
            link.position[1],
            link.position[2],
            width,
            height);
          if (point != null && visible(occlusionView, Vec3(link.position[0], link.position[1], link.position[2]),
            point.x, point.y, width, height)) {
            paintFrame(canvas, projection, link.position, link.rotation, width, height, occlusionView);
            appendMarker(linkMarkerPath, point.x, point.y, 4.0);
            hasLinkMarkers = true;
          }
        }
      }
      for (sensor in robot.sensors) {
        final showMount = annotations.mountVisible(robot.id, sensor.id);
        final showReadings = annotations.readingsVisible(robot.id, sensor.id);
        if (!showMount && !showReadings) continue;
        var linkPosition = robot.position;
        var linkRotation = robot.rotation;
        for (link in robot.links) {
          if (link.id == sensor.linkId) {
            linkPosition = link.position;
            linkRotation = link.rotation;
            break;
          }
        }
        final mountPosition = sensor.position;
        final mx = mountPosition[0];
        final my = mountPosition[1];
        final mz = mountPosition[2];
        final qx = linkRotation[0];
        final qy = linkRotation[1];
        final qz = linkRotation[2];
        final qw = linkRotation[3];
        final tx = 2 * (qy * mz - qz * my);
        final ty = 2 * (qz * mx - qx * mz);
        final tz = 2 * (qx * my - qy * mx);
        final originX = linkPosition[0] + mx + qw * tx + qy * tz - qz * ty;
        final originY = linkPosition[1] + my + qw * ty + qz * tx - qx * tz;
        final originZ = linkPosition[2] + mz + qw * tz + qx * ty - qy * tx;
        final mount = camera.projectWithMatrix(projection, originX, originY, originZ, width, height);
        if (mount == null) continue;
        final visibleMount = visible(occlusionView, Vec3(originX, originY, originZ),
          mount.x, mount.y, width, height);
        if (showMount && visibleMount) {
          appendMarker(sensorMarkerPath, mount.x, mount.y, 3.0);
          hasSensorMarkers = true;
        }
        final mountRotation = sensor.rotation;
        final rx = qw
          * mountRotation[0] + qx * mountRotation[3] + qy * mountRotation[2] - qz * mountRotation[1];
        final ry = qw
          * mountRotation[1] - qx * mountRotation[2] + qy * mountRotation[3] + qz * mountRotation[0];
        final rz = qw
          * mountRotation[2] + qx * mountRotation[1] - qy * mountRotation[0] + qz * mountRotation[3];
        final rw = qw
          * mountRotation[3] - qx * mountRotation[0] - qy * mountRotation[1] - qz * mountRotation[2];
        if (showMount && visibleMount) {
          paintFrame(canvas, projection, [originX, originY, originZ],
            [rx, ry, rz, rw], width, height, occlusionView);
        }
        final reading = sensor.reading;
        if (!showReadings || sensor.kind != "lidar" || reading == null || reading.values.length == 0
          || !visibleMount) {
          continue;
        }
        final values = reading.values;
        for (index in 0...values.length) {
          final angle = ViewportRobotAnnotations.rayAngle(index, values.length, sensor.startAngle, sensor.fieldOfView);
          final vx = Math.cos(angle);
          final vy = Math.sin(angle);
          final dx = -2 * rz * vy;
          final dy = 2 * rz * vx;
          final dz = 2 * (rx * vy - ry * vx);
          final directionX = vx + rw * dx + ry * dz - rz * dy;
          final directionY = vy + rw * dy + rz * dx - rx * dz;
          final directionZ = rw * dz + rx * dy - ry * dx;
          final distance = values.get(index);
          final hit = camera.projectWithMatrix(projection,
            originX + directionX * distance,
            originY + directionY * distance,
            originZ + directionZ * distance,
            width,
            height);
          if (hit != null && (hit.x != mount.x || hit.y != mount.y) && visible(occlusionView,
            Vec3(originX + directionX * distance, originY + directionY * distance, originZ + directionZ * distance),
            hit.x, hit.y, width, height)) {
            sensorRayPath.moveTo(mount.x, mount.y).lineTo(hit.x, hit.y);
            visibleRays++;
          }
        }
        // Every ray can project to nothing or have no length before the first scan.
      }
      if (hasLinkMarkers) canvas.fillTransient(linkMarkerPath.build(), LINK_MARKER_COLOR);
      if (hasSensorMarkers) canvas.fillTransient(sensorMarkerPath.build(), SENSOR_MARKER_COLOR);
      if (visibleRays > 0) canvas.strokeTransient(sensorRayPath.build(), SENSOR_RAY_COLOR, 1.0);
    }
  }

  function paintFrame(canvas:Canvas, projection:Transform, position:Array<Float>, rotation:Array<Float>,
      width:Float, height:Float, occlusionView:Null<SceneView>):Void {
    final frame = Transform3.fromArrays(position, rotation);
    final length = camera.distance * 0.025;
    final colors = [Color.rgba(0.85, 0.25, 0.2, 0.9), Color.rgba(0.2, 0.7, 0.3, 0.9), Color.rgba(0.25, 0.5, 1, 0.9)];
    for (axis in 0...3) {
      final end = frame.transformPointVec(Vec3(axis == 0 ? length : 0,
        axis == 1 ? length : 0, axis == 2 ? length : 0));
      final segment = camera.projectSegmentWithMatrix(projection, {
        x0: position[0],
        y0: position[1],
        z0: position[2],
        x1: end.x,
        y1: end.y,
        z1: end.z
      }, width, height);
      if (segment == null || !visible(occlusionView, end,
        segment[1].x, segment[1].y, width, height)) {
        continue;
      }
      final path = PathBuilder();
      path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
      canvas.strokeTransient(path.build(), colors[axis], 1.5);
    }
  }

  static inline function appendMarker(path:PathBuilder, x:Float, y:Float, halfSize:Float):Void {
    path.moveTo(x - halfSize,
      y - halfSize).lineTo(x + halfSize, y - halfSize).lineTo(x + halfSize, y + halfSize).lineTo(x - halfSize,
      y + halfSize).close();
  }

  /** Use the same posed, visible, sectioned scene as viewport picking. */
  function visible(view:Null<SceneView>, world:Vec3,
      screenX:Float, screenY:Float, width:Float, height:Float):Bool {
    if (view == null) return true;
    final ray = camera.screenRay(screenX, screenY, width, height);
    final distance = (world.x - ray.originX) * ray.directionX + (world.y - ray.originY) * ray.directionY
      + (world.z - ray.originZ) * ray.directionZ;
    final hit = scene.pickHitRayWithView(view, ray);
    final hitDistance:Null<Float> = hit.id == "scene" ? null : (hit.x - ray.originX) * ray.directionX
      + (hit.y - ray.originY) * ray.directionY + (hit.z - ray.originZ) * ray.directionZ;
    return ViewportAnnotations.unobstructed(distance, hitDistance, Math.max(0.00001, distance * 0.00001));
  }

  /** The closest pairs' closest points, joined: red where they collide, amber where they are only near. */
  public function paintCollisions(canvas:Canvas, pairs:Array<SceneCollisionPair>, annotations:ViewportAnnotations,
      selected:Array<String>, occlusionView:Null<SceneView>, width:Float, height:Float):Void {
    var drawn = 0;
    for (pair in pairs) {
      if (!annotations.collisionVisible(pair.a, pair.b, selected)) continue;
      if (drawn++ >= MAX_DRAWN_COLLISIONS) break;
      final a = pair.pointA;
      final b = pair.pointB;
      final color = pair.colliding() ? Color.rgba(0.95, 0.2, 0.18, 0.95) : Color.rgba(1.0, 0.66, 0.18, 0.95);
      var visiblePoints = 0;
      for (point in [a, b]) {
        final at = camera.project(point[0], point[1], point[2], width, height);
        if (at != null && visible(occlusionView, Vec3(point[0], point[1], point[2]), at.x, at.y, width, height)) {
          canvas.fillRect(Rect(at.x - 3, at.y - 3, 6, 6), color);
          visiblePoints++;
        }
      }
      if (visiblePoints != 2) continue;
      final segment = camera.projectSegment({
        x0: a[0],
        y0: a[1],
        z0: a[2],
        x1: b[0],
        y1: b[1],
        z1: b[2]
      }, width, height);
      if (segment == null) continue;
      final path = PathBuilder();
      path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
      canvas.strokeTransient(path.build(), color, 2.0);
    }
  }

  /** Whether two collision queries found the same pairs at the same points. */
  public static function sameCollisionPairs(a:Array<SceneCollisionPair>,
      b:Array<SceneCollisionPair>):Bool {
    if (a == b) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (index in 0...a.length) {
      final left = a[index];
      final right = b[index];
      if (left.a != right.a
        || left.b != right.b || left.distance != right.distance || left.colliding() != right.colliding()) {
        return false;
      }
      for (axis in 0...3) {
        if (left.pointA[axis] != right.pointA[axis]
          || left.pointB[axis] != right.pointB[axis]) {
          return false;
        }
      }
    }
    return true;
  }

  /** The pull line from the grabbed point to the cursor: green while following, amber when it cannot. */
  public function paintAssemblyDrag(canvas:Canvas, drag:FrameAssemblyDrag, width:Float, height:Float):Void {
    final from = drag.grabbedPoint();
    final to = drag.target();
    final color = drag.following() ? Color.rgba(0.25, 0.85, 0.45, 0.95) : Color.rgba(1.0, 0.62, 0.15, 0.95);
    final target = camera.project(to[0], to[1], to[2], width, height);
    if (target != null) canvas.fillRect(Rect(target.x - 4, target.y - 4, 8, 8), color);
    final segment = camera.projectSegment({
      x0: from[0],
      y0: from[1],
      z0: from[2],
      x1: to[0],
      y1: to[1],
      z1: to[2]
    }, width, height);
    if (segment == null) return;
    final path = PathBuilder();
    path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
    canvas.strokeTransient(path.build(), color, 2.0);
  }

  /** Screen-sized ring at the actual orbit pivot (the camera target without one), drawn above scene geometry. */
  public function paintOrbitPivot(canvas:Canvas, pivot:Null<Array<Float>>, width:Float, height:Float):Void {
    final point = pivot == null ? camera.project(camera.targetX,
      camera.targetY, camera.targetZ, width, height) : camera.project(pivot[0],
      pivot[1],
      pivot[2],
      width,
      height);
    if (point == null) return;
    final path = PathBuilder().roundRect(point.x - 6, point.y - 6, 12, 12, 6);
    canvas.strokeTransient(path.build(), Color.rgba(0.05, 0.06, 0.08, 0.85), 3.5);
    canvas.strokeTransient(path.build(), Color.rgba(1.0, 1.0, 1.0, 0.95), 1.5);
  }
}
