package machinekit.assembly;

import machinekit.component.BoltedFace;
import machinekit.component.MachineComponent;
import machinekit.motion.MotorFlange;
import machinekit.standard.FlatWasher;
import machinekit.standard.HexNut;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/**
 * The through bolt that holds a motor plate to a drilled motor flange, the same at every bolt hole: an ISO 4762 screw
 * with its head on the plate, an ISO 7089 washer under the head and another behind the flange, and an ISO 4032 nut.
 */
typedef MotorBoltHardware = {
  var size:String;
  var length:Float;
  var washerThickness:Float;
  /** Material and washers the screw passes before the nut, mm. */
  var stack:Float;
}

/** Selects that hardware with `JointFasteners`, from the plate and the flange's declared dimensions only. */
class MotorBoltStack {
  /** Whether the flange is drilled for bolts rather than tapped. */
  public static function drilled(flange:MotorFlange):Bool return flange.thread == null && flange.holeDiameter > 0;

  public static function derive(plate:MotorPlate):Result<MotorBoltHardware, String> {
    final flange = plate.flange;
    if (flange.thread != null && flange.holeDiameter > 0)
      return Err("This motor flange declares both a thread and a clearance hole, so its fastening is ambiguous");
    if (flange.thread != null) return Err("This motor flange is tapped. It takes screws, not through bolts");
    if (!(flange.holeDiameter > 0)) return Err("This motor flange does not state its bolt hole diameter");
    if (!(flange.flangeThickness > 0)) return Err("This motor flange does not state its thickness");
    var named = flange.screw;
    if (named == null) named = SocketHeadCapScrew.takenByHole(flange.holeDiameter)?.size;
    if (named == null || !SocketHeadCapScrew.catalog().exists(named))
      return Err('No catalogue screw fits the ${flange.holeDiameter} mm flange holes');
    final size:String = named;
    if (!FlatWasher.catalog().exists(size) || !HexNut.catalog().exists(size))
      return Err('The catalogue has no $size washer and nut');
    final washer = FlatWasher.catalog().get(size);
    // The washer keeps the wall the fastener rules ask for beyond a bearing face.
    final edge = JointFasteners.requiredEdgeRadius(SocketHeadCapScrew.catalog().get(size).diameter,
      washer.outerDiameter);
    for (hole in flange.holes) {
      if (Math.abs(hole.x) + edge > plate.size / 2 + 1e-9
        || Math.abs(hole.y) + edge > plate.size / 2 + 1e-9) {
        return Err('The plate edge is too close to a bolt hole for an $size washer. Increase the plate margin');
      }
    }

    // Both faces meet on the motor mounting plane, z = 0: the plate lies ahead of it and the flange behind it.
    final assembly = new MachineAssembly();
    assembly.addComponent("plate", new BoltSide(BoltedFace.clamped("seat", AssemblyFrames.identity(),
      [for (hole in flange.holes) {x: hole.x, y: hole.y}], plate.boltBoreDiameter(), plate.thickness, size, null, true,
      true)));
    assembly.addComponent("flange", new BoltSide(BoltedFace.through("flange",
      BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
      [for (hole in flange.holes) {x: hole.x, y: -hole.y}], flange.holeDiameter, flange.flangeThickness, size)));
    assembly.addMate("mount", "fixed", "plate", "datum", "flange", "datum");
    final derived = JointFasteners.derive(assembly);
    final errors = [for (item in derived.diagnostics.items) if (item.severity == Error) item.message];
    if (errors.length > 0) return Err('No standard $size through bolt fits this mount. ' + errors.join("; "));
    if (derived.joints.length != 1 || !derived.joints[0].nutted) return Err("No through bolt joint was derived");
    final joint = derived.joints[0];
    return Ok({
      size: joint.size, length: joint.length, washerThickness: washer.thickness, stack: joint.stack
    });
  }
}

/** One side of the joint as `JointFasteners` sees it. It is never published or purchased. */
private class BoltSide extends MachineComponent {
  final face:BoltedFace;

  public function new(face:BoltedFace) {
    super("BOLT-SIDE", "Through bolt side", "steel");
    this.face = face;
    addConnector("datum", Mount, AssemblyFrames.identity());
  }

  override public function fasteningFaces():Array<BoltedFace> return [face];
}
