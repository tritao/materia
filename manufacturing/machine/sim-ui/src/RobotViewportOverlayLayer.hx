package materia.machine.sim.ui;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.editor.viewport.ViewportOverlayLayer.ViewportOcclusionPredicate;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import materia.machine.sim.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Visibility flags read when painting robot link frames, sensor mounts, and LiDAR rays. */
interface RobotAnnotationVisibility {
  public function linksVisible():Bool;
  public function mountVisible(robot:String, sensor:String):Bool;
  public function readingsVisible(robot:String, sensor:String):Bool;
}

/** Retained path builders reused between frames for robot and sensor annotations. */
class RobotOverlayPaths {
  public final linkMarkerPath = PathBuilder();
  public final sensorMarkerPath = PathBuilder();
  public final sensorRayPath = PathBuilder();

  public function new() {}
}

/** Viewport size and camera context for painting robot annotations in one frame. */
typedef RobotOverlayFrame = {
  final width:Float;
  final height:Float;
}

/**
 * Simulation workbench `ViewportOverlayLayer` drawing robot link frames, sensor mounts,
 * and LiDAR scan rays over the 3D scene.
 */
class RobotViewportOverlayLayer implements ViewportOverlayLayer {
  public static final SCENE_KEY = ExtensionKey<RobotViewportOverlayLayer>("sim.robot-viewport-overlay",
    raw -> raw as? RobotViewportOverlayLayer);

  static final LINK_MARKER_COLOR = Color.rgba(0.2, 0.85, 0.55, 0.9);
  static final SENSOR_MARKER_COLOR = Color.rgba(1.0, 0.75, 0.2, 0.95);
  static final SENSOR_RAY_COLOR = Color.rgba(0.25, 0.8, 1.0, 0.22);

  final paths = RobotOverlayPaths();
  var robots:Array<ViewportRobotAnnotation> = [];
  var visibility:Null<RobotAnnotationVisibility> = null;
  var sourceRevision:String = "";
  var enabled:Bool = false;

  public function new() {}

  /** Returns the scene-scoped overlay layer, creating it on first access. */
  public static function forScene(scene:SceneSurface):RobotViewportOverlayLayer
    return scene.extensions.getOrCreate(SCENE_KEY, () -> RobotViewportOverlayLayer());

  /** Returns the scene-scoped overlay layer if already created. */
  public static function existing(scene:SceneSurface):Null<RobotViewportOverlayLayer>
    return scene.extensions.get(SCENE_KEY);

  /** Updates the robot annotations drawn when this layer paints through `ViewportOverlayStack`. */
  public function sync(enabled:Bool, robots:Array<ViewportRobotAnnotation>,
      visibility:Null<RobotAnnotationVisibility>, revision:String):Void {
    this.enabled = enabled;
    this.robots = robots;
    this.visibility = visibility;
    this.sourceRevision = revision;
  }

  public function key():String return !enabled ? "robots:off" : "robots:" + sourceRevision;

  public function drawsOccluded():Bool return true;

  public function paint(canvas:Canvas, _fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    paintWithOcclusion(canvas, camera, width, height, null);
  }

  public function paintOccluded(canvas:Canvas, _fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, isVisible:Null<ViewportOcclusionPredicate>):Void {
    paintWithOcclusion(canvas, camera, width, height, isVisible);
  }

  /** Paints link frames, sensor mounts, and LiDAR rays with an optional occlusion predicate. */
  public function paintWithOcclusion(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float,
      isVisible:Null<ViewportOcclusionPredicate>):Void {
    final activeVisibility = visibility;
    if (!enabled || activeVisibility == null || robots.length == 0) return;
    paintRobots(canvas, camera, robots, activeVisibility, isVisible, {width: width, height: height}, paths);
  }

  /** Link frames, sensor mounts and lidar rays of `robots`; `isVisible` hides what the scene covers, null draws all. */
  public static function paintRobots(canvas:Canvas, camera:PerspectiveCamera,
      robots:Array<ViewportRobotAnnotation>, annotations:RobotAnnotationVisibility,
      isVisible:Null<(Vec3, Float, Float, Float, Float) -> Bool>,
      frame:RobotOverlayFrame, ?sharedPaths:RobotOverlayPaths):Void {
    final width = frame.width;
    final height = frame.height;
    final projection = camera.viewProjection(width / Math.max(1.0, height));
    final buffers = sharedPaths ?? RobotOverlayPaths();
    function paintFrame(position:Array<Float>, rotation:Array<Float>):Void {
      final frameTransform = Transform3.fromArrays(position, rotation);
      final length = camera.distance * 0.025;
      final colors = [Color.rgba(0.85, 0.25, 0.2, 0.9), Color.rgba(0.2, 0.7, 0.3, 0.9), Color.rgba(0.25, 0.5, 1, 0.9)];
      for (axis in 0...3) {
        final end = frameTransform.transformPointVec(Vec3(axis == 0 ? length : 0,
          axis == 1 ? length : 0, axis == 2 ? length : 0));
        final segment = camera.projectSegmentWithMatrix(projection, {
          x0: position[0],
          y0: position[1],
          z0: position[2],
          x1: end.x,
          y1: end.y,
          z1: end.z
        }, width, height);
        if (segment == null || !checkVisible(isVisible, end,
          segment[1].x, segment[1].y, width, height)) {
          continue;
        }
        final path = PathBuilder();
        path.moveTo(segment[0].x, segment[0].y).lineTo(segment[1].x, segment[1].y);
        canvas.strokeTransient(path.build(), colors[axis], 1.5);
      }
    }
    for (robot in robots) {
      buffers.linkMarkerPath.clear();
      buffers.sensorMarkerPath.clear();
      buffers.sensorRayPath.clear();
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
          if (point != null && checkVisible(isVisible, Vec3(link.position[0], link.position[1], link.position[2]),
            point.x, point.y, width, height)) {
            paintFrame(link.position, link.rotation);
            appendMarker(buffers.linkMarkerPath, point.x, point.y, 4.0);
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
        final visibleMount = checkVisible(isVisible, Vec3(originX, originY, originZ),
          mount.x, mount.y, width, height);
        if (showMount && visibleMount) {
          appendMarker(buffers.sensorMarkerPath, mount.x, mount.y, 3.0);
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
          paintFrame([originX, originY, originZ], [rx, ry, rz, rw]);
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
          if (hit != null && (hit.x != mount.x || hit.y != mount.y) && checkVisible(isVisible,
            Vec3(originX + directionX * distance, originY + directionY * distance, originZ + directionZ * distance),
            hit.x, hit.y, width, height)) {
            buffers.sensorRayPath.moveTo(mount.x, mount.y).lineTo(hit.x, hit.y);
            visibleRays++;
          }
        }
        // Every ray can project to nothing or have no length before the first scan.
      }
      if (hasLinkMarkers) canvas.fillTransient(buffers.linkMarkerPath.build(), LINK_MARKER_COLOR);
      if (hasSensorMarkers) canvas.fillTransient(buffers.sensorMarkerPath.build(), SENSOR_MARKER_COLOR);
      if (visibleRays > 0) canvas.strokeTransient(buffers.sensorRayPath.build(), SENSOR_RAY_COLOR, 1.0);
    }
  }

  static inline function checkVisible(isVisible:Null<(Vec3, Float, Float, Float, Float) -> Bool>,
      world:Vec3, screenX:Float, screenY:Float, width:Float, height:Float):Bool
    return isVisible == null ? true : isVisible(world, screenX, screenY, width, height);

  static inline function appendMarker(path:PathBuilder, x:Float, y:Float, halfSize:Float):Void {
    path.moveTo(x - halfSize,
      y - halfSize).lineTo(x + halfSize, y - halfSize).lineTo(x + halfSize, y + halfSize).lineTo(x - halfSize,
      y + halfSize).close();
  }
}
