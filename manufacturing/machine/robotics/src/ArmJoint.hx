package materia.machine.robotics;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.MotorDrive;
import materia.machine.motion.ServoMotor;
import std.thread.Once;

/** Joint module of a serial arm: a cylindrical housing along local +Z with a fixed `stator` face at
 * z=0 and the rotating output `rotor` face at z=length. The housing belongs to the link before the
 * joint; the next link mates its `start` connector to `rotor` on a revolute joint.
 *
 * A module given a `flange` is the last joint of the arm. Its output carries the `RobotFlange`
 * plate against the housing end, so it has a `tool` connector at the flange's mounting face
 * instead of `rotor`: mate the flange's `face` to it, and a tool mates to the flange's pilot boss.
 * The recipe names the flange by its ISO 9409-1 pitch circle; 0 means no flange.
 *
 * A module may carry a `servo`, the motor inside it: it is then a `MotorDrive`, and
 * `MachineAssembly.addMotor` puts its servo on the joint it turns, usually through a `Gearbox`.
 */
class ArmJoint extends MachineComponent implements MotorDrive {
  public final flange:Null<RobotFlange>;
  /** The servo motor inside the module, or null when it is only a housing. */
  public final servo:Null<ServoMotor>;

  public function new(public final diameter:Float, public final length:Float, ?flange:RobotFlange, ?servo:ServoMotor,
      ?pocket:{
        diameter:Float,
        length:Float
      }) {
    if (!Math.isFinite(diameter) || !Math.isFinite(length)
      || !(diameter > 0) || !(length > 0)) {
      throw "Arm joint needs a positive diameter and length";
    }
    final text = '${Dimension.format(diameter)}x${Dimension.format(length)}';
    final base = flange == null ? 'ARM-JOINT-D$text' : 'ARM-JOINT-D$text-${flange.designation}';
    final readable = (servo == null ? base : '$base-${servo.designation}')
      + (pocket == null ? "" : "-POCKET-" + Dimension.format(pocket.diameter) + "x" + Dimension.format(pocket.length));
    final exact = materia.machine.component.ComponentNumberKey.encode(diameter) + ":"
      + materia.machine.component.ComponentNumberKey.encode(length) + ":" + (flange?.designation ?? "none")
      + ":" + (servo?.designation ?? "none")
      + (pocket == null ? "" : ":" + materia.machine.component.ComponentNumberKey.encode(pocket.diameter)
      + ":" + materia.machine.component.ComponentNumberKey.encode(pocket.length));
    final lossless = Float.parse(Dimension.format(diameter).trim()).unwrapOr(Float.NaN) == diameter
      && Float.parse(Dimension.format(length).trim()).unwrapOr(Float.NaN) == length
      && (pocket == null
      || (Float.parse(Dimension.format(pocket.diameter).trim()).unwrapOr(Float.NaN) == pocket.diameter
      && Float.parse(Dimension.format(pocket.length).trim()).unwrapOr(Float.NaN) == pocket.length));
    final number = readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH && lossless ? readable
      : materia.machine.component.PartNumbers.geometry("ARM-JOINT", pocket == null ? "HOUSING" : "GEARED", exact);
    super(number,
      'Arm joint module, $text mm' + (servo == null ? "" : ' with ${servo.designation}'),
      "steel 12.9",
      true);
    this.servo = servo;
    this.flange = flange;
    addConnector("stator", Mount, AssemblyFrames.axial(0, 0, 0));
    if (flange == null) {
      addConnector("rotor", Mount, AssemblyFrames.axial(0, 0, length));
    } else {
      if (!(diameter >= flange.flangeDiameter + 2)) throw "Arm joint is too narrow for its tool flange";
      addConnector("tool", Mount, flange.pinAlignedFrame(length + flange.thickness));
    }
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.robotics.arm-joint",
      [
        ComponentRecipeSupport.length("diameter", 100),
        ComponentRecipeSupport.length("length", 70),
        ComponentRecipeSupport.length("flangePitchCircle", 0),
        ComponentRecipeSupport.choice("servo",
          ["none"].concat([for (rating in ServoMotor.ratings()) rating.designation]),
          "none"),
        ComponentRecipeSupport.choice("servoBasis", ["derived", "catalog", "stated", "assumed", "measured"], "assumed")
      ],
      v -> ArmJoint(v.number("diameter"),
      v.number("length"),
      v.number("flangePitchCircle") > 0 ? materia.machine.robotics.RobotFlange(v.number("flangePitchCircle")) : null,
      v.token("servo") == "none" ? null : ServoMotor.model(v.token("servo"),
      ServoMotor.basisFromToken(v.token("servoBasis")))),
      true).procured(_ -> Make("CNC machining")));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(ArmJoint) ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setNumber("diameter",
    diameter).setNumber("length",
    length).setNumber("flangePitchCircle",
    flange?.spec?.pitchCircle ?? 0).setToken("servo",
    servo?.designation ?? "none").setToken("servoBasis",
    servo?.basisToken() ?? "assumed").setToken("material",
    materialSpec());

  override public function motorDrive():Null<MotorDrive> return servo == null ? null : this;
  public function electricalRating():Null<materia.machine.motion.ServoElectricalRating> return servo?.electricalRating();

  /** The servo inside the module as an actuator on joint `joint`; a module with no servo is not a motor. */
  public function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator {
    final motor = servo;
    if (motor == null) throw 'Arm joint "$designation" has no servo to drive a joint';
    return motor.actuator(id, joint, volts, margin, current);
  }

  override public function hasGeometry():Bool return true;

  /**
   * The stator flange, the housing, and the output disc turning on its bearing above a narrow running gap.
   * Envelope detail is the housing's cylinder, which also sets the mass.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope || length < 20) return b.label(b.cylinderZ(diameter / 2, 0, length), "Housing");
    final r = diameter / 2;
    final section = materia.cad.parametric.recording.Outline(0, 0).line(r, 0).to("stator", r, 6).line(0.94 * r,
      7).to("housing", 0.94 * r, length - 8)
      .line(0.6 * r, length - 8).line(0.6 * r, length - 7).line(0.85 * r, length - 7).to("output", 0.85 * r,
      length).line(0, length).close();
    return b.label(section.turned(b), "Housing");
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
