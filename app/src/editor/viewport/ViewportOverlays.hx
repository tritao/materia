package app.editor.viewport;

import app.blueprint.FrameAssemblyDrag;
import app.project.SceneCollision.SceneCollisionPair;
import app.simulation.ViewportRobotAnnotations;
import app.simulation.ViewportRobotAnnotations.ViewportRobotAnnotation;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.PerspectiveCamera;
import app.ui.ViewportAnnotations;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.FlatPattern;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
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

  final scene:EditorScene;
  final camera:PerspectiveCamera;
  // Kept between paints: a scan is hundreds of segments a frame.
  final linkMarkerPath = new PathBuilder();
  final sensorMarkerPath = new PathBuilder();
  final sensorRayPath = new PathBuilder();

  public function new(scene:EditorScene, camera:PerspectiveCamera) {
    this.scene = scene;
    this.camera = camera;
  }

  /** The world axes through the origin, as far as the view shows them. */
  public function paintWorkplane(canvas:Canvas, gridStep:Float, width:Float, height:Float):Void {
    // The workplane is a UI overlay that extends beyond scene geometry. Its
    // projection must not inherit the scene's tightly fitted depth range.
    var projection = camera.viewProjection(width / Math.max(1.0, height),
      Math.max(0.001, camera.distance / 10000.0),
      Math.max(100.0, camera.distance * 100.0));
    var extent = visibleAxisExtent(gridStep, width, height);
    var xAxis = new PathBuilder();
    if (appendWorldSegment(xAxis, projection, -extent, 0.0, 0.0, extent, 0.0, 0.0, width, height)) {
      canvas.strokeTransient(xAxis.build(), Color.rgba(0.72, 0.25, 0.22, 0.72), 1.5);
    }
    var yAxis = new PathBuilder();
    if (appendWorldSegment(yAxis, projection, 0.0, -extent, 0.0, 0.0, extent, 0.0, width, height)) {
      canvas.strokeTransient(yAxis.build(), Color.rgba(0.18, 0.52, 0.35, 0.72), 1.5);
    }
    // Seen straight down, the Z axis is a point; a hair off it, perspective stretches it across the sketch.
    if (scene.hasActiveSketchEdit()) return;
    var zAxis = new PathBuilder();
    if (appendWorldSegment(zAxis,
      projection,
      0.0,
      0.0,
      0.0,
      0.0,
      0.0,
      Math.min(extent, Math.max(1.0, camera.distance)),
      width,
      height)) {
      canvas.strokeTransient(zAxis.build(), Color.rgba(0.22, 0.39, 0.78, 0.82), 1.5);
    }
  }

  function visibleAxisExtent(gridStep:Float, width:Float, height:Float):Float {
    var eye = camera.eyePosition();
    var extent = Math.max(gridStep * 8.0, camera.distance * 1.5);
    var hasIntersection = false, hasHorizon = false;
    for (screenX in [0.0, width]) {
      for (screenY in [0.0, height]) {
        var ray = camera.screenRay(screenX, screenY, width, height);
        if (Math.abs(ray.directionZ) < 0.000001) {
          hasHorizon = true;
          continue;
        }
        var distance = -eye[2] / ray.directionZ;
        if (distance <= 0.0) {
          hasHorizon = true;
          continue;
        }
        hasIntersection = true;
        var x = eye[0] + ray.directionX * distance;
        var y = eye[1] + ray.directionY * distance;
        extent = Math.max(extent, Math.max(Math.abs(x - camera.targetX), Math.abs(y - camera.targetY)) * 1.2);
      }
    }
    if (hasIntersection && hasHorizon) extent = Math.max(extent, camera.distance * 80.0);
    return Math.min(5000.0, extent);
  }

  function appendWorldSegment(path:PathBuilder,
      projection:Transform,
      x0:Float,
      y0:Float,
      z0:Float,
      x1:Float,
      y1:Float,
      z1:Float,
      width:Float,
      height:Float):Bool {
    var projected = camera.projectSegmentWithMatrix(projection, x0, y0, z0, x1, y1, z1, width, height);
    if (projected == null) return false;
    path.moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y);
    return true;
  }

  /** Exact developed fold intervals projected from the sheet's export plane. */
  public function paintSheetBends(canvas:Canvas, item:EditorSceneObject, flat:FlatPattern, width:Float,
      height:Float):Void {
    for (bend in flat.bends()) {
      var path = new PathBuilder();
      var visible = false;
      for (line in bend.lines()) {
        var a = flat.plane.toWorld(new Vector(line.start.x, line.start.y, 0));
        var b = flat.plane.toWorld(new Vector(line.end.x, line.end.y, 0));
        var projected = camera.projectSegment(item.x + a.x * 0.001,
          item.y + a.y * 0.001,
          item.z + a.z * 0.001,
          item.x + b.x * 0.001,
          item.y + b.y * 0.001,
          item.z + b.z * 0.001,
          width,
          height);
        if (projected == null) continue;
        path.moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y);
        visible = true;
      }
      if (visible) {
        canvas.strokeTransient(path.build(),
          bend.up() ? Color.rgba(0.2, 0.65, 1, 1) : Color.rgba(1, 0.55, 0.15, 1),
          1.5);
      }
    }
  }

  /** Edge segments of `item`, as x0, y0, z0, x1, y1, z1 from its centre: the edges picked on a part. */
  public function paintPartEdges(canvas:Canvas, item:EditorSceneObject, segments:Array<Array<Float>>, width:Float,
      height:Float):Void {
    final path = new PathBuilder();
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
      var hasLinkMarkers = false, hasSensorMarkers = false, visibleRays = 0;
      if (annotations.linksVisible()) {
        for (link in robot.links) {
          var point = camera.projectWithMatrix(projection,
            link.position[0],
            link.position[1],
            link.position[2],
            width,
            height);
          if (point != null && visible(occlusionView, link.position[0], link.position[1], link.position[2],
            point.x, point.y, width, height)) {
            paintFrame(canvas, projection, link.position, link.rotation, width, height, occlusionView);
            appendMarker(linkMarkerPath, point.x, point.y, 4.0);
            hasLinkMarkers = true;
          }
        }
      }
      for (sensor in robot.sensors) {
        var showMount = annotations.mountVisible(robot.id, sensor.id);
        var showReadings = annotations.readingsVisible(robot.id, sensor.id);
        if (!showMount && !showReadings) continue;
        var linkPosition = robot.position, linkRotation = robot.rotation;
        for (link in robot.links) {
          if (link.id == sensor.linkId) {
            linkPosition = link.position;
            linkRotation = link.rotation;
            break;
          }
        }
        var mountPosition = sensor.position;
        var mx = mountPosition[0], my = mountPosition[1], mz = mountPosition[2];
        var qx = linkRotation[0], qy = linkRotation[1], qz = linkRotation[2], qw = linkRotation[3];
        var tx = 2 * (qy * mz - qz * my), ty = 2 * (qz * mx - qx * mz), tz = 2 * (qx * my - qy * mx);
        var originX = linkPosition[0] + mx + qw * tx + qy * tz - qz * ty;
        var originY = linkPosition[1] + my + qw * ty + qz * tx - qx * tz;
        var originZ = linkPosition[2] + mz + qw * tz + qx * ty - qy * tx;
        var mount = camera.projectWithMatrix(projection, originX, originY, originZ, width, height);
        if (mount == null) continue;
        var visibleMount = visible(occlusionView, originX, originY, originZ,
          mount.x, mount.y, width, height);
        if (showMount && visibleMount) {
          appendMarker(sensorMarkerPath, mount.x, mount.y, 3.0);
          hasSensorMarkers = true;
        }
        var mountRotation = sensor.rotation;
        var rx = qw
          * mountRotation[0] + qx * mountRotation[3] + qy * mountRotation[2] - qz * mountRotation[1];
        var ry = qw
          * mountRotation[1] - qx * mountRotation[2] + qy * mountRotation[3] + qz * mountRotation[0];
        var rz = qw
          * mountRotation[2] + qx * mountRotation[1] - qy * mountRotation[0] + qz * mountRotation[3];
        var rw = qw
          * mountRotation[3] - qx * mountRotation[0] - qy * mountRotation[1] - qz * mountRotation[2];
        if (showMount && visibleMount) {
          paintFrame(canvas, projection, [originX, originY, originZ],
            [rx, ry, rz, rw], width, height, occlusionView);
        }
        var reading = sensor.reading;
        if (!showReadings || sensor.kind != "lidar" || reading == null || reading.values.length == 0
          || !visibleMount) {
          continue;
        }
        var values = reading.values;
        for (index in 0...values.length) {
          var angle = ViewportRobotAnnotations.rayAngle(index, values.length, sensor.startAngle, sensor.fieldOfView);
          var vx = Math.cos(angle), vy = Math.sin(angle);
          var dx = -2 * rz * vy, dy = 2 * rz * vx, dz = 2 * (rx * vy - ry * vx);
          var directionX = vx + rw * dx + ry * dz - rz * dy;
          var directionY = vy + rw * dy + rz * dx - rx * dz;
          var directionZ = rw * dz + rx * dy - ry * dx;
          var distance = values.get(index);
          var hit = camera.projectWithMatrix(projection,
            originX + directionX * distance,
            originY + directionY * distance,
            originZ + directionZ * distance,
            width,
            height);
          if (hit != null && (hit.x != mount.x || hit.y != mount.y) && visible(occlusionView,
            originX + directionX * distance, originY + directionY * distance, originZ + directionZ * distance,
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
    var frame = Transform3.fromArrays(position, rotation);
    var length = camera.distance * 0.025;
    var colors = [Color.rgba(0.85, 0.25, 0.2, 0.9), Color.rgba(0.2, 0.7, 0.3, 0.9), Color.rgba(0.25, 0.5, 1, 0.9)];
    for (axis in 0...3) {
      var end = frame.transformPointVec(new Vec3(axis == 0 ? length : 0,
        axis == 1 ? length : 0, axis == 2 ? length : 0));
      var segment = camera.projectSegmentWithMatrix(projection, position[0], position[1], position[2],
        end.x, end.y, end.z, width, height);
      if (segment == null || !visible(occlusionView, end.x, end.y, end.z,
        segment[1].x, segment[1].y, width, height)) {
        continue;
      }
      var path = new PathBuilder();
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
  function visible(view:Null<SceneView>, x:Float, y:Float, z:Float,
      screenX:Float, screenY:Float, width:Float, height:Float):Bool {
    if (view == null) return true;
    var ray = camera.screenRay(screenX, screenY, width, height);
    var distance = (x - ray.originX) * ray.directionX + (y - ray.originY) * ray.directionY
      + (z - ray.originZ) * ray.directionZ;
    var hit = scene.pickHitRayWithView(view, ray.originX, ray.originY, ray.originZ,
      ray.directionX, ray.directionY, ray.directionZ);
    var hitDistance:Null<Float> = hit.id == "scene" ? null : (hit.x - ray.originX) * ray.directionX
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
      var a = pair.pointA, b = pair.pointB;
      var color = pair.colliding() ? Color.rgba(0.95, 0.2, 0.18, 0.95) : Color.rgba(1.0, 0.66, 0.18, 0.95);
      var visiblePoints = 0;
      for (point in [a, b]) {
        var at = camera.project(point[0], point[1], point[2], width, height);
        if (at != null && visible(occlusionView, point[0], point[1], point[2], at.x, at.y, width, height)) {
          canvas.fillRect(new Rect(at.x - 3, at.y - 3, 6, 6), color);
          visiblePoints++;
        }
      }
      if (visiblePoints != 2) continue;
      var segment = camera.projectSegment(a[0], a[1], a[2], b[0], b[1], b[2], width, height);
      if (segment == null) continue;
      var path = new PathBuilder();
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
      var left = a[index], right = b[index];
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
    var from = drag.grabbedPoint(), to = drag.target();
    var color = drag.following() ? Color.rgba(0.25, 0.85, 0.45, 0.95) : Color.rgba(1.0, 0.62, 0.15, 0.95);
    var target = camera.project(to[0], to[1], to[2], width, height);
    if (target != null) canvas.fillRect(new Rect(target.x - 4, target.y - 4, 8, 8), color);
    var segment = camera.projectSegment(from[0], from[1], from[2], to[0], to[1], to[2], width, height);
    if (segment == null) return;
    var path = new PathBuilder();
    path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
    canvas.strokeTransient(path.build(), color, 2.0);
  }

  /** Screen-sized ring at the actual orbit pivot (the camera target without one), drawn above scene geometry. */
  public function paintOrbitPivot(canvas:Canvas, pivot:Null<Array<Float>>, width:Float, height:Float):Void {
    var point = pivot == null ? camera.project(camera.targetX,
      camera.targetY, camera.targetZ, width, height) : camera.project(pivot[0],
      pivot[1],
      pivot[2],
      width,
      height);
    if (point == null) return;
    var path = new PathBuilder().roundRect(point.x - 6, point.y - 6, 12, 12, 6);
    canvas.strokeTransient(path.build(), Color.rgba(0.05, 0.06, 0.08, 0.85), 3.5);
    canvas.strokeTransient(path.build(), Color.rgba(1.0, 1.0, 1.0, 0.95), 1.5);
  }
}
