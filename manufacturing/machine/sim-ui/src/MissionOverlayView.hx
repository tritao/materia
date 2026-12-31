package materia.machine.sim.ui;

import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionPlayer.MissionOverlay;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.MotionGuardState;
import materia.robot.perception.Obstacle;

/**
 * Draws a running mission on the floor of the viewport, from the data `MissionPlayer.overlay` hands over
 * each frame: the route being followed (red while the guard holds the base), the edge of the costmap's
 * blocked area, the obstacles the lidar added to it as circles, and the footprint where wheel odometry
 * puts the robot. Lines only, a few hundred a frame: the costmap's edge is rebuilt when its costs change.
 */
class MissionOverlayView {
  /** Height above the floor the lines are drawn at, in metres, to keep clear of it. */
  public static inline final LIFT:Float = 0.02;
  static inline final CIRCLE_SEGMENTS:Int = 12;

  var overlay:Null<MissionOverlay> = null;
  /** The costmap's blocked-area edge as x0, y0, x1, y1 runs, and what it was drawn from. */
  var edge:Array<Float> = [];
  var edgeMap:Null<Costmap2> = null;
  var edgeRevision:Int = -1;
  /** Segments added to the path being built; a path with none cannot be stroked. */
  var appended:Int = 0;

  public function new() {}

  /** What to draw from now on; null draws nothing. */
  public function set(next:Null<MissionOverlay>):Void {
    overlay = next;
    final map = next?.costmap;
    if (map == null) {
      edge = [];
      edgeMap = null;
      edgeRevision = -1;
    } else if (map != edgeMap || map.revision != edgeRevision) {
      edge = blockedEdge(map);
      edgeMap = map;
      edgeRevision = map.revision;
    }
  }

  /** Updates the overlay directly from a `MissionController`, clearing it when inactive or hidden. */
  public function syncFrom(controller:MissionController, active:Bool):Void {
    final mission = active ? controller.currentPlayer() : null;
    set(mission?.overlay());
  }

  public function paint(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float):Void {
    final drawn = overlay;
    if (drawn == null) return;
    appended = 0;
    final blocked = switch drawn.guard {
      case Blocked(_):
        true;
      case _:
        false;
    };

    final view = {camera: camera, width: width, height: height};
    final wall = PathBuilder();
    var index = 0;
    while (index < edge.length) {
      segment(wall, view, edge[index], edge[index + 1], edge[index + 2], edge[index + 3]);
      index += 4;
    }
    stroke(canvas, wall, Color.rgba(0.95, 0.35, 0.3, 0.55), 1.0);

    final sensed = PathBuilder();
    for (obstacle in drawn.obstacles) capsule(sensed, camera, width, height, obstacle);
    stroke(canvas, sensed, Color.rgba(1.0, 0.3, 0.85, 0.9), 2.0);

    final route = PathBuilder();
    for (point in 1...drawn.route.length) {
      segment(route,
        view,
        drawn.route[point - 1].x,
        drawn.route[point - 1].y,
        drawn.route[point].x,
        drawn.route[point].y);
    }
    stroke(canvas, route, blocked ? Color.rgba(1.0, 0.2, 0.2, 0.95) : Color.rgba(1.0, 0.8, 0.2, 0.95), 2.0);

    final ghost = PathBuilder();
    final corners = drawn.outline;
    for (corner in 0...corners.length) {
      final next = corners[(corner + 1) % corners.length];
      segment(ghost, view, corners[corner].x, corners[corner].y, next.x, next.y);
    }
    final at = drawn.odometry;
    if (at != null) {
      segment(ghost,
        view,
        at.x,
        at.y,
        at.x + 0.3 * Math.cos(at.yaw),
        at.y + 0.3 * Math.sin(at.yaw));
    }
    stroke(canvas, ghost, Color.rgba(0.6, 0.85, 1.0, 0.9), 1.5);
  }

  /** An obstacle's outline: two sides along its segment and a half circle round each end. */
  function capsule(path:PathBuilder, camera:PerspectiveCamera, width:Float, height:Float, obstacle:Obstacle):Void {
    final view = {camera: camera, width: width, height: height};
    final ends = obstacle.ends();
    final r = obstacle.radiusMeters;
    final yaw = obstacle.detection.pose.yaw;
    final nx = -Math.sin(yaw) * r;
    final ny = Math.cos(yaw) * r;
    segment(path, view, ends[0].x + nx, ends[0].y + ny, ends[1].x + nx, ends[1].y + ny);
    segment(path, view, ends[0].x - nx, ends[0].y - ny, ends[1].x - nx, ends[1].y - ny);
    for (end in 0...2) {
      // The cap runs from one side, round the outer end, to the other.
      final centre = ends[end];
      final start = yaw + (end == 1 ? -Math.PI / 2 : Math.PI / 2);
      for (step in 0...CIRCLE_SEGMENTS) {
        final from = start + Math.PI * step / CIRCLE_SEGMENTS;
        final to = start + Math.PI * (step + 1) / CIRCLE_SEGMENTS;
        segment(path,
          view,
          centre.x + r * Math.cos(from),
          centre.y + r * Math.sin(from),
          centre.x + r * Math.cos(to),
          centre.y + r * Math.sin(to));
      }
    }
  }

  /** Strokes the path if any segment reached it, and starts counting for the next. */
  function stroke(canvas:Canvas, path:PathBuilder, color:Color, width:Float):Void {
    if (appended > 0) canvas.strokeTransient(path.build(), color, width);
    appended = 0;
  }

  function segment(path:PathBuilder,
      view:{camera:PerspectiveCamera, width:Float, height:Float},
      x0:Float,
      y0:Float,
      x1:Float,
      y1:Float):Void {
    final from = view.camera.project(x0, y0, LIFT, view.width, view.height);
    final to = view.camera.project(x1, y1, LIFT, view.width, view.height);
    if (from != null && to != null) {
      path.moveTo(from.x, from.y).lineTo(to.x, to.y);
      appended++;
    }
  }

  /**
   * The edge of the cells the costmap will not plan through, in map coordinates: wherever a blocked and a free
   * cell meet (the grid's border counts as free), merged into runs along each row and column.
   */
  public static function blockedEdge(map:Costmap2):Array<Float> {
    final grid = map.grid;
    final res = grid.resolutionMeters;
    final ox = grid.origin.x;
    final oy = grid.origin.y;
    function blocked(x:Int, y:Int):Bool return grid.contains(x, y) && !map.isTraversable(x, y);
    final result:Array<Float> = [];
    // Horizontal runs on the line between rows y - 1 and y.
    for (y in 0...grid.height + 1) {
      var start = -1;
      for (x in 0...grid.width + 1) {
        final edgeHere = x < grid.width && blocked(x, y - 1) != blocked(x, y);
        if (edgeHere && start < 0) start = x;
        if (!edgeHere && start >= 0) {
          result.push(ox + start * res);
          result.push(oy + y * res);
          result.push(ox + x * res);
          result.push(oy + y * res);
          start = -1;
        }
      }
    }
    // Vertical runs on the line between columns x - 1 and x.
    for (x in 0...grid.width + 1) {
      var start = -1;
      for (y in 0...grid.height + 1) {
        final edgeHere = y < grid.height && blocked(x - 1, y) != blocked(x, y);
        if (edgeHere && start < 0) start = y;
        if (!edgeHere && start >= 0) {
          result.push(ox + x * res);
          result.push(oy + start * res);
          result.push(ox + x * res);
          result.push(oy + y * res);
          start = -1;
        }
      }
    }
    return result;
  }
}
