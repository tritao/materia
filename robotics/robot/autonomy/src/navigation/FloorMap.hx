package materia.robot.navigation;

import materia.spatial.Pose2;

/** A posed obstacle box, with dimensions in metres and yaw in radians. */
typedef FloorBox = {
  var id:String;
  var x:Float;
  var y:Float;
  var z:Float;
  var halfX:Float;
  var halfY:Float;
  var halfZ:Float;
  var yaw:Float;
}

/** Rasterizes posed obstacle boxes for both navigation execution and upstream parking planners. */
class FloorMap {
  public static inline final DEFAULT_RESOLUTION:Float = 0.05;
  public static inline final DEFAULT_MARGIN:Float = 1.0;
  public static inline final DEFAULT_CLEARANCE:Float = 1.0;
  /** Leave space to detour around inflated obstacles even when only the selected goals bound the map. */
  public static function navigationMargin(footprintRadius:Float,
      inflationDistance:Float,
      resolution:Float = DEFAULT_RESOLUTION):Float {
    if (!Math.isFinite(footprintRadius) || footprintRadius < 0
      || !Math.isFinite(inflationDistance) || inflationDistance < 0 || !Math.isFinite(resolution) || resolution
      <= 0) {
      throw "Navigation map margin needs finite nonnegative footprint and inflation and a positive resolution";
    }
    return Math.max(DEFAULT_MARGIN, footprintRadius + inflationDistance + 2 * resolution);
  }
  public static function standing(boxes:Array<FloorBox>, clearance:Float):Array<FloorBox> return [for (box in boxes)
    if (box.z - box.halfZ < clearance && box.z + box.halfZ > 0.01) box];

  public static function rasterize(obstacles:Array<FloorBox>,
      poses:Array<Pose2>,
      resolution:Float,
      margin:Float,
      clearance:Float,
      frame:String):OccupancyGrid2 {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    function extend(x:Float, y:Float):Void {
      minX = Math.min(minX, x);
      maxX = Math.max(maxX, x);
      minY = Math.min(minY, y);
      maxY = Math.max(maxY, y);
    }
    final blocking = standing(obstacles, clearance);
    for (box in blocking) {
      final reach = Math.sqrt(box.halfX * box.halfX + box.halfY * box.halfY);
      extend(box.x - reach, box.y - reach);
      extend(box.x + reach, box.y + reach);
    }
    for (pose in poses) extend(pose.x, pose.y);
    if (!Math.isFinite(minX)) throw "A mobile mission needs somewhere to drive";
    // Keep world cell boundaries stable when planners consider different sets of goals.
    final originX = Math.floor((minX - margin) / resolution) * resolution;
    final originY = Math.floor((minY - margin) / resolution) * resolution;
    final width = Math.ceil((maxX + margin - originX) / resolution);
    final height = Math.ceil((maxY + margin - originY) / resolution);
    final grid = OccupancyGrid2(resolution, Pose2(originX, originY), width, height, frame, OccupancyCell.Free);
    // A cell square overlaps a box when its centre lies within the box grown by half a cell's diagonal
    // projected on each box axis; growing by the full half-diagonal is the safe side of that.
    final grow = resolution * Math.sqrt(0.5);
    for (box in blocking) {
      final c = Math.cos(box.yaw);
      final s = Math.sin(box.yaw);
      final reach = Math.sqrt(box.halfX * box.halfX + box.halfY * box.halfY) + grow;
      final low = grid.worldToCell(Pose2(box.x - reach, box.y - reach));
      final high = grid.worldToCell(Pose2(box.x + reach, box.y + reach));
      if (low == null || high == null) throw 'Obstacle "${box.id}" is off the map';
      for (cx in low.x...high.x + 1) {
        for (cy in low.y...high.y + 1) {
          final centre = grid.cellCenter(cx, cy);
          final dx = centre.x - box.x;
          final dy = centre.y - box.y;
          final along = dx * c + dy * s;
          final across = -dx * s + dy * c;
          if (Math.abs(along) <= box.halfX + grow && Math.abs(across) <= box.halfY + grow) {
            grid.setCell(cx,
              cy,
              OccupancyCell.Occupied);
          }
        }
      }
    }
    return grid;
  }
}
