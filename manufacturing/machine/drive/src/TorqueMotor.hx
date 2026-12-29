package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Frameless direct-drive torque motor. Reference row is Assumed: its outside, bore and height are not a product's. */
class TorqueMotor extends MachineComponent implements materia.machine.motion.MotorDrive {
  override public function carriesJournal():Bool return true;

  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 150, "mm"),
    P.quantity("bore", 80, "mm"),
    P.quantity("height", 45, "mm"),
    P.quantity("continuousTorque", 10, "N m"),
    P.quantity("peakTorque", 30, "N m"),
    P.quantity("ratedSpeed", 60 * 2 * Math.PI / 60, "rad/s"),
    P.quantity("maxSpeed", 120 * 2 * Math.PI / 60, "rad/s"),
    P.quantity("rotorInertia", 0.003, "kg m2"),
    P.quantity("coggingTorque", 0.03, "N m"),
    P.count("poleCount", 24),
    P.count("coggingOrder", 48),
    P.quantity("torqueConstant", 1.2, "N m/A rms"),
    P.quantity("backEmfConstant", 0.6928203230275509, "V/(rad/s)"),
    P.quantity("phaseResistance", 0.3, "ohm")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.torque-motor",
      parameters(),
      v -> TorqueMotor(v))
      .numbered(v -> 'TORQUE-MOTOR-ASSUMED-${Dimension.format(v.number("continuousTorque"))}NM-${Dimension.format(v.number("peakTorque"))}NM')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null,
          v.number("outside")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null,
          v.number("height")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("continuousTorque", "N m",
          v.number("continuousTorque")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("peakTorque", "N m", v.number("peakTorque")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("ratedSpeed", "rad/s",
          v.number("ratedSpeed")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("maxSpeed", "rad/s", v.number("maxSpeed")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("coggingTorque", "N mm", null,
          v.number("coggingTorque") * 1000)
      ]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Frameless direct-drive torque motor",
    "TORQUE-MOTOR-10NM",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("TORQUE-MOTOR-10NM", "Frameless direct-drive torque motor (reference envelope)", "aluminium 6061", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, [{name: "coggingTorque", unit: "N m"}]));
    if (parameterNumber("continuousTorque") <= 0 || parameterNumber("peakTorque") < parameterNumber("continuousTorque")
      || parameterNumber("ratedSpeed") <= 0 || parameterNumber("maxSpeed") <= parameterNumber("ratedSpeed")
      || parameterCount("poleCount") < 2 || parameterCount("poleCount") % 2 != 0
      || parameterCount("coggingOrder") < 1) {
      throw "invalid torque motor ratings";
    }
    for (k in ["rotorInertia", "torqueConstant",
      "backEmfConstant", "phaseResistance"]) {
      if (parameterNumber(k) <= 0) throw "motor rating must be positive";
    }
  }
  override public function componentType():Null<ComponentType> return recipeType();
  public var ratingsBasis:materia.material.ValueBasis {
    get {
      final metadata = EngineeringMetadata.of(this);
      if (metadata == null) throw "Motor engineering metadata missing";
      return metadata.ratingsBasis;
    }
  }
  public var continuousTorque:Float {
    get return parameterNumber("continuousTorque");
  }
  public var peakTorque:Float {
    get return parameterNumber("peakTorque");
  }
  public var ratedSpeed:Float {
    get return parameterNumber("ratedSpeed");
  }
  public var maxSpeed:Float {
    get return parameterNumber("maxSpeed");
  }
  public var rotorInertia:Float {
    get return parameterNumber("rotorInertia");
  }
  public var coggingTorque:Float {
    get return parameterNumber("coggingTorque");
  }
  override public function motorDrive():Null<materia.machine.motion.MotorDrive> return this;
  public function electricalRating():Null<materia.machine.motion.ServoElectricalRating> return {
    torqueConstant: parameterNumber("torqueConstant"),
    backEmfConstant: parameterNumber("backEmfConstant"),
    phaseResistance: parameterNumber("phaseResistance"),
    mechanicalEfficiency: 0.95
  };
  public function jointTorque(motorTorque:Float):Float {
    if (!Math.isFinite(motorTorque)) throw "invalid torque";
    return motorTorque;
  }
  public function actuator(id:String,
      joint:String, volts:Float, margin:Float, ?current:Float):materia.assembly.AssemblyDefinition.AssemblyActuator {
    return {
      id: id,
      joint: joint,
      drive: "servo",
      maxEffort: peakTorque,
      maxRate: maxSpeed,
      rotorInertia: rotorInertia,
      ratedTorque: continuousTorque,
      peakTorque: peakTorque,
      ratedSpeed: ratedSpeed,
      maxSpeed: maxSpeed,
      torqueSpeed: [0, peakTorque, ratedSpeed, peakTorque, maxSpeed, continuousTorque],
      assumed: ratingsBasis == Assumed ? ["torque motor ratings"] : null
    };
  }
  override public function hasGeometry():Bool return true;
  /** Stator and rotor across the air gap (`RingParts.framelessMotor`). Envelope detail is the annulus, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final outside = parameterNumber("outside");
    final bore = parameterNumber("bore");
    final height = parameterNumber("height");
    return detail == Envelope ? RingParts.annulus(b, outside, bore, height) : RingParts.framelessMotor(b, outside, bore,
      height);
  }
  override public function massGeometry():Null<materia.cad.modeling.Part>
    return materia.machine.component.PartRecordings.evaluate(b -> RingParts.annulus(b, parameterNumber("outside"),
      parameterNumber("bore"), parameterNumber("height")));
}
