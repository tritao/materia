import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.machine.pressbrake.ToolContactPrism;
import materia.machine.pressbrake.ToolHorn;
import materia.machine.pressbrake.ToolHornEnd;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolProfile;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendCandidates;
import materia.machine.pressbrake.planning.PressBendToolBounds;
import materia.machine.pressbrake.planning.PressBendToolSeparation;
import materia.spatial.Vec2;

/** Independent extrema and interior witnesses constrain the exact separation certificate. */
class BendToolSupportChecks {
  static var checks:Int = 0;
  public static function main():Void run();
  public static function run():Void {
    checks = 0;
    checkHornCandidates();
    final identity = Location.identity();
    final positive = zone(Math.PI / 2);
    final negative = zone(-Math.PI / 2);
    range(positive, identity, 0, 0, 5);
    range(positive, identity, 1, 0, 10);
    range(positive, identity, 2, -2, 3);
    range(negative, identity, 0, 0, 5);
    range(negative, identity, 2, -5, 0);
    final c = Math.sqrt(0.5);
    final tilted = Location(Plane(Vector(), Vector(c, 0, c), Vector(-c, 0, c)));
    range(positive, tilted, 0, 0, c * (5 * (Math.sqrt(2) - 1) + 2));
    for (angle in [0.0, 1e-8, -1e-8, Math.PI / 2, -Math.PI / 2, Math.PI, -Math.PI]) {
      final stock = zone(angle);
      for (placement in [identity, tilted, Location.translation(Vector(7, -3, 11)).compose(tilted)]) {
        for (axis in [
          Vector.X(),
          Vector.Y(),
          Vector.Z(),
          Vector(1, 2, 3).normalized()
        ]) {
          final bound = PressBendToolBounds.projectionAlong(stock, placement, axis);
          for (i in 0...201) {
            for (along in [0.0, 10.0]) {
              for (depth in [0.0, 1.0, 2.0]) {
                final value = placement.plane.toWorld(stock.point(i / 200, along, depth)).dot(axis);
                check(value >= bound[0] - 1e-8 && value <= bound[1] + 1e-8,
                  "Exact support contains independent interior and boundary samples");
              }
            }
          }
        }
      }
    }
    final hem = BendZone(2, identity, Math.PI, 2 * Math.PI, 10, 2, 2);
    range(hem, identity, 0, 0, 2);
    range(hem, identity, 2, -2, 2);
    check(!PressBendToolSeparation.clear(hem, identity, tool(rect(4, -0.1, 2, 0.2), 0.9, 1.1)),
      "Zero-radius hem retains its interior material witness");
    check(PressBendToolSeparation.clear(positive, identity, tool(rect(1, -4, 8, 2), 0, 5)),
      "Exact face tangency remains clear");
    check(!PressBendToolSeparation.clear(positive, identity, tool(rect(-20, -20, 40, 40), -20, 20)),
      "Containing tool cannot receive a clearance certificate");
    check(!PressBendToolSeparation.clear(positive, identity, tool(rect(2, 0.5, 2, 1), 2, 4)),
      "Known annular material penetration cannot receive clearance");
    final disk = WallOutline([Segment.arc(Vec2(4, 1), 2, 0, 2 * Math.PI)]);
    check(!PressBendToolSeparation.clear(positive, identity, tool(disk, 2, 4)),
      "Rounded tool penetration retains material ownership");
    // These points lie strictly inside the strip. Each small tool contains its witness;
    // the certificate must refuse clearance across both signs and oblique placements.
    for (stock in [positive, negative]) {
      for (placement in [identity, tilted]) {
        for (i in 1...10) {
          final point = placement.plane.toWorld(stock.point(i / 10, 5, 1));
          final obstacle = tool(rect(point.y - 0.1, point.z - 0.1, 0.2, 0.2), point.x - 0.1, point.x + 0.1);
          check(!PressBendToolSeparation.clear(stock, placement, obstacle),
            "Interior witness forbids a false separation certificate");
        }
      }
    }
    trace("Bend tool support checks passed: " + checks);
  }
  static function checkHornCandidates():Void {
    final sheet = SheetDemoParts.p1();
    final punch:ToolProfile = Punch(ToolingCatalogue.straight());
    final die = ToolRow([ToolSegment(SingleV(ToolingCatalogue.dies()[1]), 200)], []);
    final plain = ToolStation("plain",
      ToolRow([ToolSegment(punch, 100), ToolSegment(punch, 50)], [0]),
      die,
      700);
    final relieved = ToolStation("relieved",
      ToolRow([ToolSegment(punch, 100, ToolHorn(ToolHornEnd.Left, 25, 25)), ToolSegment(punch, 50)],
      [0]),
      die,
      700);
    final plainGeometry = PressGeometryChecksFixture.reference(ToolLayout(1600, [plain]), true, 30);
    final hornGeometry = PressGeometryChecksFixture.reference(ToolLayout(1600, [relieved]), true, 30);
    check(!BendCandidates.centers(sheet, sheet.bends()[0], plain, plainGeometry, true, false).contains(-25),
      "Unrelieved fixture has no event or midpoint at the horn transition alignment");
    check(BendCandidates.centers(sheet, sheet.bends()[0], relieved, hornGeometry, true, false).contains(-25),
      "Horn boundary at -75 mm aligned with the -50 mm seam end contributes center -25 mm");
  }
  static function zone(angle:Float):BendZone return BendZone(1, Location.identity(), angle, 2 * Math.PI, 10, 2, 1);
  static function range(stock:BendZone, placement:Location, axis:Int, low:Float, high:Float):Void {
    final actual = PressBendToolBounds.projection(stock, placement, axis);
    check(Math.abs(actual[0] - low) <= 1e-8 && Math.abs(actual[1] - high) <= 1e-8,
      "Analytic coordinate extrema match independent dimensions");
  }
  static function rect(y:Float, z:Float, width:Float, height:Float):WallOutline return WallOutline.polygon([
    Vec2(y, z),
    Vec2(y + width, z),
    Vec2(y + width, z + height),
    Vec2(y, z + height)
  ]);
  static function tool(section:WallOutline, first:Float,
      last:Float):ToolContactPrism return ToolContactPrism(section,
    first,
    last);
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
}
