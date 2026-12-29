package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.gantry.GantryParts.GantryBoredBracket;
import materia.machine.gantry.GantryParts.GantryExtrusion;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.robotics.RobotFlange;
import materia.machine.structural.TSlotExtrusion;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;

/** Floor-mounted external axis. Dimensions and cable-chain clearance are design assumptions,
 * while the rack ratio and drive envelope come from its physical parts. Coordinates are mm.
 */
class LinearTrack extends AxisBuilder {
  public final axis:AxisSpec;
  public final flange:RobotFlange;
  public final mountZero:AssemblyFrame;
  public final railMargin:Float;
  /** Unoccupied longitudinal strip beside the carriage for the moving service chain. */
  public final cableChainRoom:{minY:Float, maxY:Float, minZ:Float, maxZ:Float} = {
    minY: 360.0,
    maxY: 480.0,
    minZ: 0.0,
    maxZ: 120.0
  };
  public final assumedFields:Array<String> = [
    "travel",
    "rail spacing",
    "carriage dimensions",
    "frame dimensions",
    "cable chain room",
    "supply voltage",
    "driver current",
    "microsteps"
  ];

  function drawing(role:String):String return "TRK" + "-" + role.toUpperCase();

  public function new(travel:Float = 3000, initial:Float = 0) {
    super();
    if (!Math.isFinite(travel) || travel <= 0 || !Math.isFinite(initial) || initial < 0
      || initial > travel) {
      throw "Track needs positive finite travel and an initial coordinate inside it";
    }
    axis = {id: "track", lower: 0.0, upper: travel, initial: initial};
    flange = RobotFlange(63);
    final guide = LinearRailBlock.metric("HGH15CA").spec;
    final blockOffset = 140.0;
    railMargin = guide.railEndMargin + guide.blockLength / 2 + 50;
    final start = -railMargin - blockOffset;
    final length = travel + 2 * (railMargin + blockOffset);
    final up = [0.0, 0, 1];
    final along = [1.0, 0, 0];
    final frame = TSlotExtrusion(80);
    final railTop = 80 + guide.railHeight;
    final carriageBottom = railTop + guide.blockHeight - guide.railHeight;
    final flangeZero = AssemblyFrames.translation(0, 0, carriageBottom + 25 + flange.thickness);
    final adapterHeight = flange.pilotHeight + 3;
    mountZero = AssemblyFrames.translation(0, 0, flangeZero.z + adapterHeight);
    group("Track");
    place("frameLeft", GantryExtrusion(frame, length), AxisBuilder.orient(start, -170, 40, up, along));
    attach("frameRight",
      GantryExtrusion(frame, length), AxisBuilder.orient(start, 170, 40, up, along), "frameLeft");
    for (end in [0, 1]) {
      attach('frameEnd$end',
        GantryPlate(drawing("frameEnd"), "track end", 80, 420, 40),
        AssemblyFrames.translation(end == 0 ? start - 40 : start + length + 40, 0, 0),
        "frameLeft");
    }
    for (side in ["Left", "Right"]) {
      attach('rail$side',
        LinearRail.metric("HGH15CA", length),
        AxisBuilder.orient(start, side == "Left" ? -170 : 170, railTop, up, along),
        'frame$side');
    }
    slide(axis,
      "railLeft",
      "blockLeftRear",
      LinearRailBlock.metric("HGH15CA"),
      AxisBuilder.orient(-blockOffset, -170, railTop, up, along),
      {x: 1.0, y: 0.0, z: 0.0});
    attach("carriage",
      GantryPlate(drawing("carriage"), "track carriage", 520, 560, 25),
      AssemblyFrames.translation(0, 0, carriageBottom),
      "blockLeftRear");
    for (side in ["Left", "Right"]) {
      for (end in ["Rear", "Front"]) {
        final id = 'block$side$end';
        if (id == "blockLeftRear") continue;
        attach(id,
          LinearRailBlock.metric("HGH15CA"),
          AxisBuilder.orient(end == "Rear" ? -blockOffset : blockOffset, side == "Left" ? -170 : 170, railTop, up,
          along),
          "carriage");
      }
    }
    attach("armMount", flange, flangeZero, "carriage");
    attach("armAdapter",
      GantryBoredBracket(drawing("armAdapter"),
      "track arm adapter",
      {width: 280, depth: 280, height: adapterHeight},
      {face: AssemblyFrames.identity(), clearanceDiameter: flange.pilotDiameter + 0.5}),
      flangeZero,
      "armMount");
    addMemberConnector("armAdapter", "floor", AssemblyFrames.axial(0, 0, adapterHeight));
    exposeConnector("armMount", "armAdapter", "floor");

    final motor = NemaStepper.frame(34);
    final rating = motor.rating();
    if (rating == null) throw "Track motor needs rated drive data";
    final driverCurrent = Math.min(rating.ratedCurrent, 3.0);
    final motorFace = AxisBuilder.orient(0, -310, 98, up, [0.0, 1, 0]);
    // Two side struts leave the pinion's complete swept disc clear.
    for (side in [-1, 1]) {
      attach(side < 0 ? "motorSupportLeft" : "motorSupportRight",
        GantryPlate(drawing("motorSupport"), "track motor strut", 20, 36, 12),
        AssemblyFrames.translation(side * 38, -292, carriageBottom - 12),
        "carriage");
    }
    attach("motorPlate",
      GantryPlate(drawing("motorPlate"),
      "track motor mount",
      motor.spec.face + 12,
      motor.spec.face + 12,
      6,
      motor,
      AssemblyFrames.identity()),
      motorFace,
      "motorSupportLeft");
    attach("motor", motor, motorFace, "motorPlate");
    final moduleSize = 2.0;
    final width = 20.0;
    final pinion = SpurGear(moduleSize,
      20,
      width,
      SpurGear.STANDARD_PRESSURE_ANGLE,
      0,
      0,
      motor.variant.shaftDiameter);
    final pinionY = motorFace.y + motor.variant.shaftLength - width;
    final rackPitch = Math.PI * moduleSize;
    final rackMargin = Math.ceil((railMargin + blockOffset) / rackPitch) * rackPitch;
    final rack = Rack(moduleSize,
      Math.ceil((travel + 2 * rackMargin) / rackPitch),
      width,
      SpurGear.STANDARD_PRESSURE_ANGLE,
      12);
    final pinionPose = AxisBuilder.orient(0, pinionY, motorFace.z, up, [0.0, 1, 0]);
    final rackMount = materia.machine.structural.SimpleRackMount.build(this,
      "rackSupport",
      {axis: axis, direction: along, pinion: pinion, pinionPose: pinionPose, rack: rack},
      {id: "frameLeft", width: 80, height: 80});
    attach("powerSupply",
      PowerSupply(materia.machine.control.power.DcVoltage(48), materia.machine.control.power.DcCurrent(10), 1),
      AssemblyFrames.translation(start, 550, 0),
      "frameLeft");
    driveRack({axis: axis,
      id: "pinion",
      motor: "motor",
      pinion: pinion,
      pose: pinionPose,
      rackMount: rackMount,
      rackId: "rack",
      rack: rack,
      driverForMotor: _ -> {
        attach("driver",
          MotorDriver("GENERIC-DM542", materia.machine.control.power.PhaseRmsCurrent(driverCurrent), 16),
          AssemblyFrames.translation(start + 150, 550, 0),
          "frameLeft");
        connectPorts("driver-power", "powerSupply", "power1", "driver", "power");
        return "driver";
      }
    });
  }

  /** Preserve the arm's level and its drives; only its floor interface is mated here. */
  public function includeArm(id:String, arm:MachineAssembly):Void {
    final floor = arm.connector("floor");
    withGroup("Robot", () -> include(id, arm));
    for (name in arm.portNames()) {
      final port = arm.port(name, id);
      exposePort(id + "/" + name, port.instanceId, port.portName);
    }
    final mount = connector("armMount");
    addMate(id + "-mount",
      "fixed",
      mount.instanceId,
      mount.connectorName,
      id + "/" + floor.instanceId,
      floor.connectorName);
  }
}
