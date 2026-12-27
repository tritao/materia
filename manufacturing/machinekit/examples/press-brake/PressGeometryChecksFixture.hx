import cadkit.modeling.Location;
import cadkit.modeling.Vector;
import machinekit.pressbrake.ToolLayout;
import machinekit.pressbrake.ToolProfiles;
import machinekit.pressbrake.planning.ConvexPrism;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressEnvelope;
import machinekit.pressbrake.planning.PressFingerDatum;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressMachineMember;
import machinekit.pressbrake.planning.PressStationGeometry;
import machinekit.pressbrake.planning.PressTravel;
import std.collections.ReadonlyArray;

/** Independent reference dimensions; production geometry comes only from the assembly. */
class PressGeometryChecksFixture {
  static function member(id:String, motion:Int, pieces:ReadonlyArray<ConvexPrism>):PressMachineMember
    return new PressMachineMember(id, pieces, (ram, x, r, depth) -> Location.translation(switch motion {
      case 1: new Vector(0, 0, -ram);
      case 2: new Vector(0, x, 0);
      case 3: new Vector(0, x, r);
      case _: new Vector();
    }));

  /** Independent reference fixture for the fixed WC67Y-class dimensions in the plan. */
  public static function reference(layout:ToolLayout, withR:Bool = true, fingerHalfSpacing:Float = 300):PressGeometry {
    if (layout == null || layout.bedLength != 1600 || layout.stations().length == 0)
      throw "Reference press geometry needs tooling on the 1600 mm bed";
    var stations:Array<PressStationGeometry> = [];
    var fingerTop = Math.POSITIVE_INFINITY;
    for (station in layout.stations()) {
      var dieTop = 800 + ToolProfiles.height(station.dies.profile);
      fingerTop = Math.min(fingerTop, dieTop);
      stations.push(new PressStationGeometry(station.id, dieTop, 0, dieTop + 80));
    }
    var members = [
      member("bed", 0,
        PressCollisionGeometry.box(MachineMember("bed"), "bed", new PressEnvelope(-800, -90, 600, 800, 90, 800),
        new Vector()).pieces()),
      member("gaugeX", 2,
        PressCollisionGeometry.box(MachineMember("gaugeX"), "gaugeX", new PressEnvelope(-400, -40, 660, 400, 40, 720),
        new Vector()).pieces())
    ];
    if (withR) {
      members.push(member("gaugeR", 3,
        PressCollisionGeometry.box(MachineMember("gaugeR"), "gaugeR",
        new PressEnvelope(-400, 20, fingerTop - 40, 400, 60, fingerTop), new Vector()).pieces()));
    }
    for (side in [-1, 1]) {
      var id = side < 0 ? "frameLeft" : "frameRight", center = side * 825;
      var boxes = [
        new PressEnvelope(center - 25, -100, 0, center + 25, 230, 800),
        new PressEnvelope(center - 25, 230, 0, center + 25, 500, 1600),
        new PressEnvelope(center - 25, -100, 1120, center + 25, 230, 1600)
      ];
      var pieces:Array<ConvexPrism> = [];
      for (box in boxes) {
        for (piece in PressCollisionGeometry.box(MachineMember(id), id + ":volume:" + pieces.length,
          box, new Vector()).pieces()) {
          pieces.push(piece);
        }
      }
      members.push(member(id, 0, pieces));
    }
    members.unshift(member("ram", 1,
      PressCollisionGeometry.box(MachineMember("ram"), "ram", new PressEnvelope(-775, -25, 1120, 775, 25, 1340),
      new Vector()).pieces()));
    for (side in [-1, 1]) {
      var id = side < 0 ? "fingerLeft" : "fingerRight";
      members.push(member(id, 3,
        PressCollisionGeometry.box(MachineMember(id), id,
        new PressEnvelope(side * fingerHalfSpacing - 10, 0, fingerTop - 20, side * fingerHalfSpacing + 10, 60,
        fingerTop + 1),
        new Vector()).pieces()));
    }
    return new PressGeometry(1600, 800, 320, 230, 40 * 1000 * 9.80665, StopControlled, layout,
      new PressEnvelope(-775, -25, 1120, 775, 25, 1340), new PressTravel(0, 100), new PressTravel(0, 500),
      new PressTravel(0, withR ? 120 : 0), stations, [
        new PressEnvelope(-fingerHalfSpacing - 10, 0, fingerTop - 20, -fingerHalfSpacing + 10, 60, fingerTop + 1),
        new PressEnvelope(fingerHalfSpacing - 10, 0, fingerTop - 20, fingerHalfSpacing + 10, 60, fingerTop + 1)
      ], [
        new PressFingerDatum("fingerLeft", -fingerHalfSpacing, 0, fingerTop),
        new PressFingerDatum("fingerRight", fingerHalfSpacing, 0, fingerTop)
      ], members, new PressTravel(0, 100));
  }
}
