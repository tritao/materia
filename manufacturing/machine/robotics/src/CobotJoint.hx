package materia.machine.robotics;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.motion.Gearbox;
import materia.machine.motion.ServoMotor;
import std.thread.Once;

/** An assumed strain-wave cobot module: housing, gearhead and
 * an integrated servo. The geometric pocket removes the installed gearhead's
 * volume from the housing. Output ratings describe the generic size family.
 */
class CobotJoint extends GearedArmJoint implements materia.machine.motion.EncoderPart {
  public static inline final RATIO:Float = 100;
  public static inline final EFFICIENCY:Float = 0.85;
  public final gearbox:Gearbox;
  public final motor:ServoMotor;
  public final outputRatedTorque:Float;
  public final outputPeakTorque:Float;
  /** Assumed amplifier classes, with headroom above each module's phase RMS peak. */
  public final driverCurrent:materia.machine.control.power.PhaseRmsCurrent;
  static final recipe = Once<ComponentType>();

  public function new(public final size:Int,
      speedDegrees:Float = 180,
      public final inputPilotDepth:Float = 0,
      public final wristStator:Bool = false,
      public final wristRotor:Bool = false) {
    if (size < 0 || size > 4 || !(speedDegrees > 0) || !Math.isFinite(speedDegrees) || inputPilotDepth < 0
      || !Math.isFinite(inputPilotDepth)) {
      throw "Cobot module needs size 0–4 and a positive joint speed";
    }
    final diameters = [75.0, 96, 110, 140, 150];
    final lengths = [30.0, 40, 50, 70, 65];
    final pockets = [40.0, 60, 70, 100, 110];
    final pocketLengths = [25.0, 30, 40, 50, 55];
    final torques = [12.0, 28, 56, 150, 330];
    final rate = speedDegrees * Math.PI / 180 * RATIO;
    final torque = torques[size] / (RATIO * EFFICIENCY);
    final servo = ServoMotor({
      designation: 'COBOT-SERVO-$size-${speedDegrees}-P${inputPilotDepth}',
      ratedTorque: torque,
      peakTorque: 2 * torque,
      ratedSpeed: 0.8 * rate,
      maxSpeed: rate,
      rotorInertia: (size + 1) * 1e-5,
      encoderCounts: 131072,
      bodyDiameter: pockets[size] - 2,
      bodyLength: pocketLengths[size] - 2,
      shaftDiameter: 8,
      shaftLength: 10,
      electrical: ServoMotor.lowVoltageWinding(torque, 0.8 * rate, rate)
    },
      Assumed);
    super(diameters[size], lengths[size], pockets[size], pocketLengths[size], null, servo);
    motor = servo;
    driverCurrent = materia.machine.control.power.PhaseRmsCurrent([6.0, 8, 16, 40, 100][size]);
    outputRatedTorque = torques[size];
    outputPeakTorque = 2 * outputRatedTorque;
    gearbox = Gearbox(RATIO, EFFICIENCY, pocketDiameter - 1, pocketLength - 1 - inputPilotDepth, 8, true);
    gearbox.setMaterial(size == 2 ? "aluminium 6061" : "steel");
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    // Assumed bulk mass allocation for the generic module, not vendor casing metallurgy.
    // Sizes 2/4 allocate more package mass to the housing; size 2 uses a lighter gearhead shell.
    setMaterial(size == 2 || size == 4 ? "steel" : "aluminium 6061");
    addConnector("gearheadSeat", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0.5 + inputPilotDepth));
  }

  /** Round the outside of the housing while retaining the drive pocket and both mating planes. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final r = diameter / 2;
    final body = b.label(Outline(0, 0).line(r, 0).round("stator-round", 2).to("side", r, length)
      .round("rotor-round", 2).line(0, length).close().turned(b), "Body");
    var tools:Array<Feature> = [b.label(b.cylinderZ(pocketDiameter / 2, -1, pocketLength), "Pocket")];
    if (wristStator) {
      final stator = CobotWristMount.recordHousingCuts(b, this, false);
      for (k => tool in stator.tools) tools.push(b.label(tool, stator.labels[k]));
    }
    if (wristRotor) tools = tools.concat(CobotWristMount.recordRotorPocket(b, this));
    return b.label(b.cutAll(body, tools), "Housing");
  }

  /** Explicit physical drive gains select CSP interpolation, including on an
   * uncoupled joint. Assumption: peak torque at 0.01 motor radians of error,
   * with critical damping for the stated rotor inertia. Reflected load inertia
   * and the drive loop rate determine integration when the arm is compiled.
   */
  override public function actuator(id:String,
      joint:String, volts:Float, margin:Float, ?current:Float):materia.assembly.AssemblyDefinition.AssemblyActuator {
    final result = super.actuator(id, joint, volts, margin, current);
    final stiffness = motor.rating.peakTorque / 0.01;
    final assumed:Array<String> = result.assumed == null ? [] : [for (label in result.assumed) label];
    assumed.push("servo position-loop gains");
    return {
      id: result.id,
      joint: result.joint,
      maxEffort: result.maxEffort,
      maxRate: result.maxRate,
      rotorInertia: result.rotorInertia,
      fullStepsPerRevolution: result.fullStepsPerRevolution,
      drive: result.drive,
      torqueSpeed: result.torqueSpeed,
      holdingTorque: result.holdingTorque,
      ratedTorque: result.ratedTorque,
      peakTorque: result.peakTorque,
      ratedSpeed: result.ratedSpeed,
      maxSpeed: result.maxSpeed,
      encoderCounts: result.encoderCounts,
      servoStiffness: stiffness,
      servoDamping: 2 * Math.sqrt(stiffness * motor.rating.rotorInertia),
      encoder: result.encoder,
      gearRatio: result.gearRatio,
      gearEfficiency: result.gearEfficiency,
      assumed: assumed,
      microsteps: result.microsteps,
      maxStepRate: result.maxStepRate,
      assumptions: result.assumptions,
      positionLoopRate: result.positionLoopRate,
      processVelocity: result.processVelocity,
      brake: result.brake,
      cylinder: result.cylinder,
      gearStiffness: result.gearStiffness,
      servoEncoderPlacement: result.servoEncoderPlacement,
      servoBandwidthHz: result.servoBandwidthHz,
      servoDampingRatio: result.servoDampingRatio
    };
  }

  /** Assumed absolute encoder on the joint output, independent of the motor feedback. */
  public function encoder(id:String, joint:String):materia.assembly.AssemblyDefinition.AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: "absolute",
    counts: 131072
  };

  public static function moduleRecipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.robotics.cobot-joint",
      [
        ComponentRecipeSupport.scalar("size", 2),
        ComponentRecipeSupport.scalar("speedDegrees", 180),
        ComponentRecipeSupport.length("inputPilotDepth", 0),
        ComponentRecipeSupport.flag("wristStator", false),
        ComponentRecipeSupport.flag("wristRotor", false)
      ],
      v -> CobotJoint(v.number("size").toInt(),
      v.number("speedDegrees"),
      v.number("inputPilotDepth"),
      v.boolean("wristStator"),
      v.boolean("wristRotor")))
      .numbered(v -> 'COBOT-ASSUMED-S${v.number("size").toInt()}-${materia.machine.component.Dimension.format(v.number("speedDegrees"))}DPS-P${materia.machine.component.Dimension.format(v.number("inputPilotDepth"))}-${v.boolean("wristStator") ? "S" : "N"}${v.boolean("wristRotor") ? "R" : "N"}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final index = v.number("size").toInt();
        if (index < 0 || index > 4) throw "Invalid cobot module size";
        final torque = [12.0, 28, 56, 150, 330][index];
        return [
          materia.machine.component.Procurement.ProcurementCodec.requirement("ratedOutputTorque", "N m", torque),
          materia.machine.component.Procurement.ProcurementCodec.requirement("peakOutputTorque", "N m", 2 * torque),
          materia.machine.component.Procurement.ProcurementCodec.requirement("maximumOutputSpeed", "deg/s",
            v.number("speedDegrees")),
          materia.machine.component.Procurement.ProcurementCodec.requirement("encoderResolution", "count/rev", 131072),
          materia.machine.component.Procurement.ProcurementCodec.requirement("inputPilotDepth", "mm", null, null,
            v.number("inputPilotDepth")),
          materia.machine.component.Procurement.ProcurementCodec.choice("wristStator",
            v.boolean("wristStator") ? "true" : "false"),
          materia.machine.component.Procurement.ProcurementCodec.choice("wristRotor",
            v.boolean("wristRotor") ? "true" : "false")
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return moduleRecipeType();
  override public function values():ComponentValues {
    return ComponentValues().setNumber("size", size).setNumber("speedDegrees",
      motor.rating.maxSpeed / RATIO * 180 / Math.PI).setNumber("inputPilotDepth",
      inputPilotDepth).setBoolean("wristStator",
      wristStator).setBoolean("wristRotor",
      wristRotor).setToken("material",
      materialSpec());
  }
}
