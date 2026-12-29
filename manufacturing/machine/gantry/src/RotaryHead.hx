package materia.machine.gantry;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryBoredBracket;
import materia.machine.gantry.GantryParts.GantryIdlerPin;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.Gearbox;
import materia.machine.motion.ServoMotor;
import materia.machine.robotics.RobotFlange;
import materia.machine.standard.DeepGrooveBearing;

/** A head's travel is the intersection of its cable allowance and mechanical stop. */
typedef RotaryHeadJoint = {
  var id:String;
  var motor:String;
  var gearbox:String;
  var lower:Float;
  var upper:Float;
  var cableWrap:Float;
  var hardStop:Null<Float>;
}

private typedef RotaryAxisSpec = {
  final id:String;
  final parent:String;
  final shaft:String;
  final part:MachineComponent;
  final pose:AssemblyFrame;
  final axis:{x:Float, y:Float, z:Float};
  final cableWrap:Float;
  final hardStop:Null<Float>;
  final motor:String;
  final gearbox:String;
}

/** Servo/gearhead mechanics in a local frame with +Z toward the tool.
 * Drivers and their power wiring belong to the carrying machine's fixed cabinet.
 * Dimensions, cable allowances and generic drive ratings are stated design assumptions.
 */
class RotaryHead extends AxisBuilder {
  /** Assumed low-voltage winding for a 48 V DC servo bus. */
  static inline final SERVO_DESIGNATION:String = "GENERIC-LV-SERVO-50W";
  public final rotaryJoints:Array<RotaryHeadJoint> = [];
  public final flange:RobotFlange;
  public final flangeZero:AssemblyFrame;
  /** Driver phase current and brake-resistor demand derived from the installed motor curve. */
  public final driverPhaseCurrent:materia.machine.control.power.PhaseRmsCurrent;
  public final regenerativePower:Float;
  /** Conservative radial clearance for every permitted C/A pose, in millimetres. */
  public final radialEnvelopeMm:Float;
  /** Furthest extent toward the tool over permitted poses, in millimetres. */
  public final axialEnvelopeMm:Float;
  public static inline final C_OUTPUT:Float = 133;
  public static inline final A_AXIS:Float = 255;
  public static inline final A_REACH:Float = 70;
  public static inline final A_STOP_TOP:Float = 210;

  function drawing(role:String):String return (hasTilt ? "CAHEAD" : "CHEAD") + "-" + role.toUpperCase();

  public function new(public final hasTilt:Bool = false, cCableWrap:Float = Math.PI, aCableWrap:Float = Math.PI / 2) {
    super();
    for (value in [cCableWrap, aCableWrap]) {
      if (!Math.isFinite(value) || value <= 0
        || value > Math.PI) {
        throw "A rotary head cable allowance must be positive and at most one full turn";
      }
    }
    flange = RobotFlange(50);
    final servo = ServoMotor.model(SERVO_DESIGNATION);
    driverPhaseCurrent = materia.machine.control.power.PhaseRmsCurrent(servo.rating.peakTorque
      / servo.rating.electrical.torqueConstant);
    radialEnvelopeMm = hasTilt
      ? Math.sqrt(Math.pow(126 + servo.rating.bodyLength, 2) + Math.pow(servo.rating.bodyDiameter / 2,
      2)) : Math.sqrt(50 * 50 + 40 * 40);
    axialEnvelopeMm = hasTilt ? A_AXIS + Math.max(Math.sqrt(A_REACH * A_REACH + Math.pow(flange.flangeDiameter / 2, 2)),
      Math.sqrt(Math.pow(A_REACH + flange.pilotHeight, 2) + Math.pow(flange.pilotDiameter / 2, 2))) : C_OUTPUT
      + flange.thickness + flange.pilotHeight;
    flangeZero = hasTilt
      ? AssemblyFrames.translation(0, 0, A_AXIS + A_REACH)
      : AssemblyFrames.translation(0, 0, C_OUTPUT + flange.thickness);
    regenerativePower = (hasTilt ? 2 : 1) * servo.rating.peakTorque * servo.rating.ratedSpeed;
    place("mount",
      GantryBoredBracket(drawing("mount"), "rotary head mount", {width: 100, depth: 80, height: 8},
      {face: AssemblyFrames.identity(), clearanceDiameter: flange.pilotDiameter + 0.5}),
      AssemblyFrames.identity());
    addMemberConnector("mount", "mount", AssemblyFrames.axial(0, 0, 0));
    exposeConnector("mount", "mount", "mount");
    for (side in [-1, 1]) {
      attach(side < 0 ? "supportLeft" : "supportRight",
        GantryPlate(drawing("support"), "head motor support", 20, 80, 77),
        AssemblyFrames.translation(side * 40, 0, 8),
        "mount");
    }
    attach("motorPlate",
      GantryBoredBracket(drawing("motorPlate"), "head motor plate", {width: 100, depth: 80, height: 8},
      {face: AssemblyFrames.identity(), clearanceDiameter: 10.5}),
      AssemblyFrames.translation(0, 0, 85),
      "supportLeft");
    attach("cMotor", ServoMotor.model(SERVO_DESIGNATION), AssemblyFrames.translation(0, 0, 85), "motorPlate");
    attach("cGearbox", Gearbox(130, 0.85, 60, 40, 10, true), AssemblyFrames.translation(0, 0, 93), "motorPlate");
    turn({
      id: "c",
      parent: "cGearbox",
      shaft: "cShaft",
      part: GantryIdlerPin(drawing("cShaft"), 10, 18),
      pose: AssemblyFrames.translation(0, 0, C_OUTPUT),
      axis: {x: 0, y: 0, z: 1},
      cableWrap: cCableWrap,
      hardStop: null,
      motor: "cMotor",
      gearbox: "cGearbox"
    });
    if (hasTilt) {
      buildTilt(aCableWrap);
      attach("outputFlange", flange, flangeZero, "aStem");
    } else {
      attach("outputFlange", flange, flangeZero, "cShaft");
    }
    exposeConnector("toolFlange", "outputFlange", "face");
  }

  function buildTilt(cableWrap:Float):Void {
    attach("forkBase",
      GantryPlate(drawing("forkBase"), "rotary fork base", 252, 180, 8),
      AssemblyFrames.translation(0, 0, C_OUTPUT),
      "cShaft");
    final axisFrame = AxisBuilder.orient(0, 0, A_AXIS - C_OUTPUT - 8, [0.0, 0, 1], [1.0, 0, 0]);
    final bearing = DeepGrooveBearing.metric("6000");
    for (side in [-1, 1]) {
      attach(side < 0 ? "forkLeft" : "forkRight",
        GantryBoredBracket(drawing(side < 0 ? "forkLeft" : "forkRight"), "rotary fork arm",
        {width: 12, depth: 180, height: 149},
        {face: axisFrame, clearanceDiameter: side < 0 ? 10.5 : bearing.outside}),
        AssemblyFrames.translation(side * 120, 0, C_OUTPUT + 8),
        "forkBase");
    }
    attach("aMotor",
      ServoMotor.model(SERVO_DESIGNATION), AxisBuilder.orient(-126, 0, A_AXIS, [0.0, 0, 1], [
        1.0,
        0,
        0
      ]), "forkLeft");
    attach("aGearbox",
      Gearbox(130, 0.85, 60, 40, 10, true),
      AxisBuilder.orient(-114, 0, A_AXIS, [0.0, 0, 1], [1.0, 0, 0]),
      "forkLeft");
    attach("aBearing", bearing, AxisBuilder.orient(114, 0, A_AXIS, [0.0, 0, 1], [1.0, 0, 0]),
      "forkRight");
    // The outer flange rim reaches a stop bar before the fork's lower bridge.
    final radius = flange.flangeDiameter / 2;
    final hardStop = Math.acos((A_STOP_TOP - A_AXIS) / Math.sqrt(A_REACH * A_REACH + radius * radius))
      - Math.atan2(radius,
      A_REACH);
    for (side in [-1, 1]) {
      attach(side < 0 ? "aStopNegative" : "aStopPositive",
        GantryPlate(drawing("aStop"), "A hard stop", 252, 40, 10),
        AssemblyFrames.translation(0, side * 70, A_STOP_TOP - 10),
        "forkBase");
    }
    turn({
      id: "a",
      parent: "aGearbox",
      shaft: "aShaft",
      part: GantryIdlerPin(drawing("aShaft"), 10, 208),
      pose: AxisBuilder.orient(-74, 0, A_AXIS, [0.0, 0, 1], [1.0, 0, 0]),
      axis: {x: 1, y: 0, z: 0},
      cableWrap: cableWrap,
      hardStop: hardStop,
      motor: "aMotor",
      gearbox: "aGearbox"
    });
    attach("aStem",
      GantryBoredBracket(drawing("aStem"),
      "A flange stem",
      {width: 40, depth: 20, height: A_REACH - flange.thickness + 6},
      {face: AxisBuilder.orient(0, 0, 6, [0.0, 0, 1], [1.0, 0, 0]), clearanceDiameter: 10.2}),
      AssemblyFrames.translation(0, 0, A_AXIS - 6),
      "aShaft");
  }

  function turn(spec:RotaryAxisSpec):Void {
    final hardStop = spec.hardStop;
    final bound = hardStop == null ? spec.cableWrap : Math.min(spec.cableWrap, hardStop);
    hang(spec.shaft, spec.part, spec.pose, spec.parent);
    addMateOnAxis(spec.id,
      "revolute",
      spec.parent,
      'to-${spec.shaft}',
      spec.shaft,
      'attach-${spec.shaft}',
      {
        axis: AssemblyVector.of(spec.axis),
        value: 0,
        limits: {
          lower: -bound,
          upper: bound,
          velocity: null,
          effort: null,
          assumptions: [{quantity: "position limit", label: "stated rotary head cable allowance"}]
        }
      });
    rotaryJoints.push({
      id: spec.id,
      motor: spec.motor,
      gearbox: spec.gearbox,
      lower: -bound,
      upper: bound,
      cableWrap: spec.cableWrap,
      hardStop: spec.hardStop
    });
  }

  /** Attach the head's motors to cabinet drivers already wired in the carrying assembly. */
  public function bindDrives(machine:MachineAssembly, prefix:String, drivers:Array<String>):Void {
    if (drivers.length != rotaryJoints.length) throw "Each rotary head motor needs a cabinet driver";
    function path(id:String):String return prefix == "" ? id : prefix + "/" + id;
    for (index in 0...rotaryJoints.length) {
      final joint = rotaryJoints[index];
      machine.addMotor(path(joint.id + "Drive"),
        path(joint.id),
        path(joint.motor),
        drivers[index],
        0.5,
        {gearbox: path(joint.gearbox)});
    }
  }
}

class CHead extends RotaryHead {
  public function new(cCableWrap:Float = Math.PI) super(false, cCableWrap);
}

class CaHead extends RotaryHead {
  public function new(cCableWrap:Float = Math.PI, aCableWrap:Float = Math.PI / 2) super(true, cCableWrap, aCableWrap);
}
