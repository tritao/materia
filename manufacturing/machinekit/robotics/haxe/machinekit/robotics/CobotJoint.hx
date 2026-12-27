package machinekit.robotics;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.motion.Gearbox;
import machinekit.motion.ServoMotor;

/** An assumed strain-wave cobot module: housing, gearhead and
 * an integrated servo. The geometric pocket removes the installed gearhead's
 * volume from the housing. Output ratings describe the generic size family.
 */
class CobotJoint extends GearedArmJoint implements machinekit.motion.EncoderPart {
  public static inline final RATIO:Float = 100;
  public static inline final EFFICIENCY:Float = 0.85;
  public final size:Int;
  public final inputPilotDepth:Float;
  public final wristStator:Bool;
  public final wristRotor:Bool;
  public final gearbox:Gearbox;
  public final motor:ServoMotor;
  public final outputRatedTorque:Float;
  public final outputPeakTorque:Float;
  /** Assumed amplifier classes, with headroom above each module's phase RMS peak. */
  public final driverCurrent:machinekit.power.PhaseRmsCurrent;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(size:Int,
      speedDegrees:Float = 180,
      inputPilotDepth:Float = 0,
      wristStator:Bool = false,
      wristRotor:Bool = false) {
    if (size < 0 || size > 4 || !(speedDegrees > 0) || !Math.isFinite(speedDegrees) || inputPilotDepth < 0
      || !Math.isFinite(inputPilotDepth)) {
      throw "Cobot module needs size 0–4 and a positive joint speed";
    }
    var diameters = [75.0, 96, 110, 140, 150];
    var lengths = [30.0, 40, 50, 70, 65];
    var pockets = [40.0, 60, 70, 100, 110];
    var pocketLengths = [25.0, 30, 40, 50, 55];
    var torques = [12.0, 28, 56, 150, 330];
    var rate = speedDegrees * Math.PI / 180 * RATIO;
    var torque = torques[size] / (RATIO * EFFICIENCY);
    var servo = new ServoMotor({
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
    this.size = size;
    driverCurrent = new machinekit.power.PhaseRmsCurrent([6.0, 8, 16, 40, 100][size]);
    this.inputPilotDepth = inputPilotDepth;
    this.wristStator = wristStator;
    this.wristRotor = wristRotor;
    outputRatedTorque = torques[size];
    outputPeakTorque = 2 * outputRatedTorque;
    gearbox = new Gearbox(RATIO, EFFICIENCY, pocketDiameter - 1, pocketLength - 1 - inputPilotDepth, 8, true);
    gearbox.setMaterial(size == 2 ? "aluminium 6061" : "steel");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    // Assumed bulk mass allocation for the generic module, not vendor casing metallurgy.
    // Sizes 2/4 allocate more package mass to the housing; size 2 uses a lighter gearhead shell.
    setMaterial(size == 2 || size == 4 ? "steel" : "aluminium 6061");
    addConnector("gearheadSeat", Mount, materia.assembly.AssemblyFrames.axial(0, 0, 0.5 + inputPilotDepth));
  }

  /** Round the outside of the housing while retaining the drive pocket and both mating planes. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var r = diameter / 2;
    var body = b.label(new Outline(0, 0).line(r, 0).round("stator-round", 2).to("side", r, length)
      .round("rotor-round", 2).line(0, length).close().turned(b), "Body");
    var tools:Array<Feature> = [b.label(b.cylinderZ(pocketDiameter / 2, -1, pocketLength), "Pocket")];
    if (wristStator) {
      var stator = CobotWristMount.recordHousingCuts(b, this, false);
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
    var result = super.actuator(id, joint, volts, margin, current);
    var stiffness = motor.rating.peakTorque / 0.01;
    var assumed:Array<String> = result.assumed == null ? [] : [for (label in result.assumed) label];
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
    return recipe.get(() -> new ComponentType("machinekit.robotics.cobot-joint",
      [
        ComponentRecipeSupport.scalar("size", 2),
        ComponentRecipeSupport.scalar("speedDegrees", 180),
        ComponentRecipeSupport.length("inputPilotDepth", 0),
        ComponentRecipeSupport.flag("wristStator", false),
        ComponentRecipeSupport.flag("wristRotor", false)
      ],
      v -> new CobotJoint(v.number("size").toInt(),
      v.number("speedDegrees"),
      v.number("inputPilotDepth"),
      v.boolean("wristStator"),
      v.boolean("wristRotor")))
      .numbered(v -> 'COBOT-ASSUMED-S${v.number("size").toInt()}-${machinekit.component.Dimension.format(v.number("speedDegrees"))}DPS-P${machinekit.component.Dimension.format(v.number("inputPilotDepth"))}-${v.boolean("wristStator") ? "S" : "N"}${v.boolean("wristRotor") ? "R" : "N"}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        var index = v.number("size").toInt();
        if (index < 0 || index > 4) throw "Invalid cobot module size";
        var torque = [12.0, 28, 56, 150, 330][index];
        return [
          machinekit.component.Procurement.ProcurementCodec.requirement("ratedOutputTorque", "N m", torque),
          machinekit.component.Procurement.ProcurementCodec.requirement("peakOutputTorque", "N m", 2 * torque),
          machinekit.component.Procurement.ProcurementCodec.requirement("maximumOutputSpeed", "deg/s",
            v.number("speedDegrees")),
          machinekit.component.Procurement.ProcurementCodec.requirement("encoderResolution", "count/rev", 131072),
          machinekit.component.Procurement.ProcurementCodec.requirement("inputPilotDepth", "mm", null, null,
            v.number("inputPilotDepth")),
          machinekit.component.Procurement.ProcurementCodec.choice("wristStator",
            v.boolean("wristStator") ? "true" : "false"),
          machinekit.component.Procurement.ProcurementCodec.choice("wristRotor",
            v.boolean("wristRotor") ? "true" : "false")
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return moduleRecipeType();
  override public function values():ComponentValues {
    return new ComponentValues().setNumber("size", size).setNumber("speedDegrees",
      motor.rating.maxSpeed / RATIO * 180 / Math.PI).setNumber("inputPilotDepth",
      inputPilotDepth).setBoolean("wristStator",
      wristStator).setBoolean("wristRotor",
      wristRotor).setToken("material",
      materialSpec());
  }
}
