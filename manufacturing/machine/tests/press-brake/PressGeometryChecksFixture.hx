import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolProfiles;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.machine.pressbrake.planning.PressEnvelope;
import materia.machine.pressbrake.planning.PressFingerDatum;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressMachineMember;
import materia.machine.pressbrake.planning.PressStationGeometry;
import materia.machine.pressbrake.planning.PressTravel;
import std.collections.ReadonlyArray;

/** Independent reference dimensions; production geometry comes only from the assembly. */
class PressGeometryChecksFixture {
  static function member(id:String, motion:Int, pieces:ReadonlyArray<ConvexPrism>):PressMachineMember
    return PressMachineMember(id, pieces, (ram, x, r, depth) -> Location.translation(switch motion {
      case 1: Vector(0, 0, -ram);
      case 2: Vector(0, x, 0);
      case 3: Vector(0, x, r);
      case _: Vector();
    }));

  /** Independent reference fixture for the fixed WC67Y-class dimensions in the plan. */
  public static function reference(layout:ToolLayout, withR:Bool = true, fingerHalfSpacing:Float = 300):PressGeometry {
    if (layout == null || layout.bedLength != 1600 || layout.stations().length == 0)
      throw "Reference press geometry needs tooling on the 1600 mm bed";
    final stations:Array<PressStationGeometry> = [];
    var fingerTop = Math.POSITIVE_INFINITY;
    for (station in layout.stations()) {
      final dieTop = 800 + ToolProfiles.height(station.dies.profile);
      fingerTop = Math.min(fingerTop, dieTop);
      stations.push(PressStationGeometry(station.id, dieTop, 0, dieTop + 80));
    }
    final members = [
      member("bed", 0,
        PressCollisionGeometry.box(MachineMember("bed"), "bed", PressEnvelope(-800, -90, 600, 800, 90, 800),
        Vector()).pieces()),
      member("gaugeX", 2,
        PressCollisionGeometry.box(MachineMember("gaugeX"), "gaugeX", PressEnvelope(-400, -40, 660, 400, 40, 720),
        Vector()).pieces())
    ];
    if (withR) {
      members.push(member("gaugeR", 3,
        PressCollisionGeometry.box(MachineMember("gaugeR"), "gaugeR",
        PressEnvelope(-400, 20, fingerTop - 40, 400, 60, fingerTop), Vector()).pieces()));
    }
    for (side in [-1, 1]) {
      final id = side < 0 ? "frameLeft" : "frameRight";
      final center = side * 825;
      final boxes = [
        PressEnvelope(center - 25, -100, 0, center + 25, 230, 800),
        PressEnvelope(center - 25, 230, 0, center + 25, 500, 1600),
        PressEnvelope(center - 25, -100, 1120, center + 25, 230, 1600)
      ];
      final pieces:Array<ConvexPrism> = [];
      for (box in boxes) {
        for (piece in PressCollisionGeometry.box(MachineMember(id), id + ":volume:" + pieces.length,
          box, Vector()).pieces()) {
          pieces.push(piece);
        }
      }
      members.push(member(id, 0, pieces));
    }
    members.unshift(member("ram", 1,
      PressCollisionGeometry.box(MachineMember("ram"), "ram", PressEnvelope(-775, -25, 1120, 775, 25, 1340),
      Vector()).pieces()));
    for (side in [-1, 1]) {
      final id = side < 0 ? "fingerLeft" : "fingerRight";
      members.push(member(id, 3,
        PressCollisionGeometry.box(MachineMember(id), id,
        PressEnvelope(side * fingerHalfSpacing - 10, 0, fingerTop - 20, side * fingerHalfSpacing + 10, 60,
        fingerTop + 1),
        Vector()).pieces()));
    }
    return PressGeometry({
      bedLength: 1600,
      bedTopHeight: 800,
      openHeight: 320,
      throatY: 230,
      capacityN: 40 * 1000 * 9.80665
    }, StopControlled, layout, {
      ram: PressTravel(0, 100),
      depth: PressTravel(0, 100),
      backgaugeX: PressTravel(0, 500),
      backgaugeR: PressTravel(0, withR ? 120 : 0)
    }, {
      ramEnvelope: PressEnvelope(-775, -25, 1120, 775, 25, 1340),
      stations: stations,
      fingers: [
        PressEnvelope(-fingerHalfSpacing - 10, 0, fingerTop - 20, -fingerHalfSpacing + 10, 60, fingerTop + 1),
        PressEnvelope(fingerHalfSpacing - 10, 0, fingerTop - 20, fingerHalfSpacing + 10, 60, fingerTop + 1)
      ],
      contacts: [
        PressFingerDatum("fingerLeft", -fingerHalfSpacing, 0, fingerTop),
        PressFingerDatum("fingerRight", fingerHalfSpacing, 0, fingerTop)
      ],
      members: members
    });
  }
}
