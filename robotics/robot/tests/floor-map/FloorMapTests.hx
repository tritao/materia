import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.FloorMap;
import materia.robot.navigation.FloorMap.FloorBox;
import materia.robot.navigation.OccupancyCell;
import materia.spatial.Pose2;

class FloorMapTests {
  static var assertions:Int = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function box(id:String, z:Float):FloorBox return {
    id: id,
    x: 0,
    y: 0,
    z: z,
    halfX: 0.1,
    halfY: 0.8,
    halfZ: 0.1,
    yaw: Math.PI / 4
  };
  public static function main():Void {
    final start = Pose2(-1.5, 0);
    final goal = Pose2(1.5, 0);
    final obstacles = [box("barrier", 0.2), box("floor", -0.1), box("overhead", 2.0)];
    final standing = FloorMap.standing(obstacles, 1.0);
    check(standing.length == 1 && standing[0].id == "barrier",
      "Floor and overhead geometry do not block a floor route");
    final grid = FloorMap.rasterize(obstacles, [start, goal], 0.05, 1, 1, "map");
    final center:materia.robot.navigation.GridCell2 = grid.worldToCell(Pose2())
      ?? throw Exception("Missing center cell");
    check(grid.cell(center.x, center.y) == OccupancyCell.Occupied, "The posed barrier occupies its centre");
    final costs = Costmap2(grid, 0.2);
    final planner = AStarPlanner(costs);
    final route = planner.plan(start, goal);
    check(route.length > 3.0, "Navigation finds a detour around a rotated CAD obstacle");
    for (pose in route.poses()) {
      final cell:materia.robot.navigation.GridCell2 = grid.worldToCell(pose) ?? throw Exception("Missing cell");
      check(costs.isTraversable(cell.x, cell.y), "Every planned waypoint clears the inflated obstacle");
    }
    var rejected = false;
    try planner.plan(start, Pose2()) catch (_:Exception) rejected = true;
    check(rejected, "An occupied parking pose is rejected");
    check(obstacles.length == 3, "Mapping does not change its source obstacle list");
    final expanded = FloorMap.rasterize(obstacles, [start, goal, Pose2(-3.127, 2.013)], 0.05, 1, 1, "map");
    for (x in 0...20) {
      for (y in 0...20) {
        final pose = Pose2(-0.975 + x * 0.1, -0.975 + y * 0.1);
        final old:materia.robot.navigation.GridCell2 = grid.worldToCell(pose)
          ?? throw Exception("Missing original cell");
        final added:materia.robot.navigation.GridCell2 = expanded.worldToCell(pose)
          ?? throw Exception("Missing expanded cell");
        check(grid.cell(old.x, old.y) == expanded.cell(added.x, added.y),
          "Extra candidate goals do not move rasterized world obstacles");
      }
    }
    final table:FloorBox = {id: "table", x: 2, y: 0, z: 0.2, halfX: 0.15, halfY: 0.45, halfZ: 0.2, yaw: 0};
    final west = Pose2(0.35, 0);
    final east = Pose2(3.65, 0);
    final goals = [Pose2(-1.5, -0.8), west, east];
    final radius = Math.sqrt(2.45 * 2.45 + 0.82 * 0.82) / 2;
    final clipped = AStarPlanner(Costmap2(FloorMap.rasterize([table], goals, 0.05, 1, 1, "map"),
      radius,
      true,
      0.3,
      1.5));
    var clippedRoute = false;
    try clipped.plan(west, east) catch (_:Exception) clippedRoute = true;
    check(clippedRoute, "A fixed one-metre map margin clips the enlarged carrier's detour");
    final roomy = AStarPlanner(Costmap2(FloorMap.rasterize([table], goals, 0.05,
      FloorMap.navigationMargin(radius, 0.3), 1, "map"),
      radius,
      true,
      0.3,
      1.5));
    final detour = roomy.plan(west, east);
    check(detour.length > east.x - west.x, "Footprint-derived bounds preserve the route between selected stations");
    check(FloorMap.navigationMargin(0.3, 0.3) == 1, "Light carrier mapping keeps its existing margin");
    println('RobotKit floor map tests passed ($assertions assertions)');
  }
}
