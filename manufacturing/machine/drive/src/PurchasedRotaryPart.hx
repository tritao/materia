package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.IncludedInPurchase;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingHoles;
import std.thread.Once;

/** One purchased unit, split into fixed/rotating envelopes solely for kinematics.
    The rotor is included in the unit's BOM; no internal bearing/motor construction is invented. */
class PurchasedRotaryPart extends MachineComponent implements MotorDrive implements EncoderPart {
  public static inline final PURCHASE_ID = "PURCHASED-DD-200-210";
  public final axis:RotaryAxisSpec;
  public final variant:String;
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return RotaryAxisSpec.parameters().concat([
    P.choice("variant", ["body", "rotor", "adapter"], "body"),
    P.length("adapterHeight", 92),
    P.length("adapterOutside", 270)
  ]);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.purchased-rotary-part",
      parameters(),
      v -> PurchasedRotaryPart(v),
      true).procured(v -> v.token("variant") == "adapter" ? Make("steel machining") : Buy(null, null, null))
      .requiringInputs(["faceDiameter", "bore"], [
        "continuousTorque",
        "peakTorque",
        "ratedSpeed",
        "maxSpeed",
        "loadCapacity"
      ]));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    variant = v.token("variant");
    axis = RotaryAxisSpec(v, "housing", "housing", "housing");
    super(if (variant == "body") PURCHASE_ID else if (variant == "rotor") "PURCHASED-DD-ROTOR"
      else "ROTARY-AXIS-SEAT-ADAPTER",
      if (variant == "body")
      "Purchased direct-drive table; specification in STRAIN_WAVE_RESEARCH.md; mounting interface provisional"
      else if (variant == "rotor") "Rotating envelope included in purchased table"
      else "Ground steel table seat adapter, provisional mounting pattern",
      "steel",
      false,
      v);
    var catalogueRatings = true;
    for (name in ["continuousTorque", "peakTorque", "ratedSpeed", "maxSpeed", "loadCapacity"]) {
      if (v.token(name + "Basis") != "Catalog") catalogueRatings = false;
    }
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", if (variant == "adapter") "Stated" else if (catalogueRatings) "Catalog" else "Assumed")
      .setToken("errorsBasis", "Assumed")
      .setToken("source", catalogueRatings ? v.token("continuousTorqueReason") : "")));
    final height = if (variant == "body") axis.number("height") - axis.number("faceThickness")
      else if (variant == "rotor") axis.number("faceThickness") else v.number("adapterHeight");
    if (height <= 0
      || axis.number("mass") <= axis.number("rotatingMass")) {
      throw "invalid purchased rotary mass/envelope";
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, height));
    if (variant == "rotor") {
      addFacet(IncludedInPurchase(PURCHASE_ID));
      final j = axis.number("rotorInertia") * 1e6;
      declareMass(axis.number("rotatingMass"),
        Vector(0, 0, height / 2),
        InertiaTensor(j / 2, 0, 0, j / 2, 0, j));
    } else if (variant == "body") {
      final mass = axis.number("mass") - axis.number("rotatingMass");
      final r = axis.number("housingDiameter") / 2;
      final b = axis.number("bore") / 2;
      final iz = mass * (r * r + b * b) / 2;
      final ix = mass * (3 * (r * r + b * b) + height * height) / 12;
      declareMass(mass, Vector(0, 0, height / 2), InertiaTensor(ix, 0, 0, ix, 0, iz));
      addPort({name: "air", kind: Pneumatic, role: Consumer, iface: Unspecified, required: true});
      addPort({name: "encoderCable", kind: Signal, role: Supply, iface: Unspecified, required: true});
      addPort({name: "driverAc", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: true});
      addPort({name: "clampRelease", kind: Signal, role: Consumer, iface: Unspecified, required: true});
      addPort({name: "clampReleased", kind: Signal, role: Supply, iface: Unspecified, required: false});
      addPort({name: "rotaryUnion", kind: Hydraulic, role: Passive, iface: Unspecified, required: false});
      addConnector("airService", Mount, AssemblyFrames.axial(0, -axis.number("barrelDiameter") / 2, height / 3));
      addConnector("cableService", Mount, AssemblyFrames.axial(axis.number("barrelDiameter") / 2, 0, height / 3));
      addConnector("unionAccess", Mount, AssemblyFrames.axial(0, 0, 0));
    }
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  /**
   * Each envelope turned round the bore: the body's flange and barrel with six bolts through the flange, the rotor's face with its centering
   * recess and six face bolts through it, or the adapter ring. The outside and the bore are named.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final bore = axis.number("bore") / 2;
    if (variant == "body") {
      final h = axis.number("height") - axis.number("faceThickness");
      final flange = axis.number("flangeThickness");
      final r = axis.number("housingDiameter") / 2;
      final body = materia.cad.parametric.recording.Outline(bore, 0).line(r, 0).to("outside", r,
        flange).line(axis.number("barrelDiameter") / 2, flange)
        .line(axis.number("barrelDiameter") / 2, h).line(bore, h).close("bore").turned(b);
      return b.label(b.holes(b.label(body, "Flange and barrel"),
        MountingHoles.clearance(materia.cad.parametric.HolePattern.polar(6, axis.number("flangePcd"),
        Math.PI / 6), 11, flange, "flange-bolt")), "Flange bolts");
    }
    if (variant == "rotor") {
      final h = axis.number("faceThickness");
      final r = axis.number("faceDiameter") / 2;
      final centering = axis.number("centeringDiameter") / 2;
      final face = materia.cad.parametric.recording.Outline(bore, 0).line(r, 0).to("outside", r, h).line(centering,
        h).line(centering, h - 3)
        .line(bore, h - 3).close("bore").turned(b);
      return b.label(b.holes(b.label(face, "Face"),
        MountingHoles.clearance(materia.cad.parametric.HolePattern.polar(6, axis.number("facePcd"), Math.PI / 6), 6.8,
        h, "face-bolt")), "Face bolts");
    }
    final h = parameterNumber("adapterHeight");
    final r = parameterNumber("adapterOutside") / 2;
    return b.label(materia.cad.parametric.recording.Outline(bore, 0).line(r, 0).to("outside", r, h).line(bore,
      h).close("bore").turned(b), "Adapter");
  }
  override public function motorDrive():Null<MotorDrive> return variant == "body" ? this : null;
  public function electricalRating():Null<ServoElectricalRating> return {
    torqueConstant: axis.number("torqueConstant"),
    backEmfConstant: axis.number("backEmfConstant"),
    phaseResistance: axis.number("phaseResistance"),
    mechanicalEfficiency: 0.95
  };
  public function actuator(id:String,
      joint:String, volts:Float, margin:Float, ?current:Float):materia.assembly.AssemblyDefinition.AssemblyActuator {
    return {
      id: id,
      joint: joint,
      drive: "servo",
      maxEffort: axis.number("peakTorque"),
      maxRate: axis.number("maxSpeed"),
      rotorInertia: 0,
      ratedTorque: axis.number("continuousTorque"),
      peakTorque: axis.number("peakTorque"),
      ratedSpeed: axis.number("ratedSpeed"),
      maxSpeed: axis.number("maxSpeed"),
      torqueSpeed: [
        0,
        axis.number("peakTorque"),
        axis.number("ratedSpeed"),
        axis.number("peakTorque"),
        axis.number("maxSpeed"),
        axis.number("continuousTorque")
      ],
      assumed: ["Electrical constants and driver input tolerance assumed; rotating inertia is in the rotor's declared physical tensor, not counted twice"]
    };
  }
  public function encoder(id:String, joint:String):materia.assembly.AssemblyDefinition.AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: "absolute",
    counts: axis.number("encoderCounts").toInt()
  };
}
