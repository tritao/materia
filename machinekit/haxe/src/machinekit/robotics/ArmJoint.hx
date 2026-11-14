package machinekit.robotics;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.MotorDrive;
import machinekit.motion.ServoMotor;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;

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
  public final diameter:Float;
  public final length:Float;
  public final flange:Null<RobotFlange>;
  /** The servo motor inside the module, or null when it is only a housing. */
  public final servo:Null<ServoMotor>;

  public function new(diameter:Float, length:Float, ?flange:RobotFlange, ?servo:ServoMotor, ?pocket:{diameter:Float, length:Float}) {
    if (!Math.isFinite(diameter) || !Math.isFinite(length)
      || !(diameter > 0) || !(length > 0)) throw "Arm joint needs a positive diameter and length";
    var text = '${Dimension.format(diameter)}x${Dimension.format(length)}';
    var base = flange == null ? 'ARM-JOINT-D$text' : 'ARM-JOINT-D$text-${flange.designation}';
    var readable = (servo == null ? base : '$base-${servo.designation}')
      + (pocket == null ? "" : "-POCKET-" + Dimension.format(pocket.diameter) + "x" + Dimension.format(pocket.length));
    var exact = machinekit.component.ComponentNumberKey.encode(diameter) + ":"
      + machinekit.component.ComponentNumberKey.encode(length) + ":" + (flange == null ? "none" : flange.designation)
      + ":" + (servo == null ? "none" : servo.designation)
      + (pocket == null ? "" : ":" + machinekit.component.ComponentNumberKey.encode(pocket.diameter)
        + ":" + machinekit.component.ComponentNumberKey.encode(pocket.length));
    var lossless = Std.parseFloat(Dimension.format(diameter)) == diameter
      && Std.parseFloat(Dimension.format(length)) == length
      && (pocket == null || (Std.parseFloat(Dimension.format(pocket.diameter)) == pocket.diameter
        && Std.parseFloat(Dimension.format(pocket.length)) == pocket.length));
    var number = readable.length <= machinekit.component.PartNumberLint.MAX_LENGTH && lossless ? readable
      : machinekit.component.PartNumbers.geometry("ARM-JOINT", pocket == null ? "HOUSING" : "GEARED", exact);
    super(
      number,
      'Arm joint module, $text mm' + (servo == null ? "" : ' with ${servo.designation}'),
      "steel 12.9",
      true
    );
    this.servo = servo;
    this.diameter = diameter;
    this.length = length;
    this.flange = flange;
    addConnector("stator", Mount, AssemblyFrames.axial(0, 0, 0));
    if (flange == null) {
      addConnector("rotor", Mount, AssemblyFrames.axial(0, 0, length));
    } else {
      if (!(diameter >= flange.flangeDiameter + 2)) throw "Arm joint is too narrow for its tool flange";
      addConnector("tool", Mount, flange.pinAlignedFrame(length + flange.thickness));
    }
  }

  static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.robotics.arm-joint",
      [
        ComponentRecipeSupport.length("diameter", 100),
        ComponentRecipeSupport.length("length", 70),
        ComponentRecipeSupport.length("flangePitchCircle", 0),
        ComponentRecipeSupport.choice(
          "servo",
          ["none"].concat([for (rating in machinekit.motion.ServoMotor.ratings()) rating.designation]),
          "none"
        ),
        ComponentRecipeSupport.choice("servoBasis", ["derived", "catalog", "stated", "assumed", "measured"], "assumed")
      ],
      v -> new ArmJoint(
        v.number("diameter"),
        v.number("length"),
        v.number("flangePitchCircle") > 0 ? new machinekit.robotics.RobotFlange(v.number("flangePitchCircle")) : null,
        v.token("servo") == "none" ? null : machinekit.motion.ServoMotor.model(
          v.token("servo"),
          machinekit.motion.ServoMotor.basisFromToken(v.token("servoBasis"))
        )
      ),
      true
    ).procured(_ -> Make("CNC machining")));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return Std.isExactType(this,
    ArmJoint) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues().setNumber("diameter",
    diameter).setNumber(
      "length",
      length
    ).setNumber(
      "flangePitchCircle",
      flange == null ? 0 : flange.spec.pitchCircle
    ).setToken(
      "servo",
      servo == null ? "none" : servo.designation
    ).setToken(
      "servoBasis",
      servo == null ? "assumed" : servo.basisToken()
    ).setToken(
      "material",
      materialSpec()
    );

  override public function motorDrive():Null<MotorDrive> return servo == null ? null : this;
  public function electricalRating():Null<machinekit.motion.ServoElectricalRating
    > return servo == null ? null : servo.electricalRating();

  /** The servo inside the module as an actuator on joint `joint`; a module with no servo is not a motor. */
  public function actuator(id:String, joint:String, volts:Float, margin:Float, ?current:Float):AssemblyActuator {
    var motor = servo;
    if (motor == null) throw 'Arm joint "$designation" has no servo to drive a joint';
    return motor.actuator(id, joint, volts, margin, current);
  }

  override public function hasGeometry():Bool return true;

  /**
	 * The stator flange, the housing, and the output disc turning on its bearing above a narrow running gap.
	 * Envelope detail is the housing's cylinder, which also sets the mass.
	 */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    if (detail == Envelope || length < 20) return b.label(b.cylinderZ(diameter / 2, 0, length), "Housing");
    var r = diameter / 2;
    var section = new cadkit.parametric.recording.Outline(0, 0).line(r, 0).to("stator", r, 6).line(0.94 * r, 7).to("housing", 0.94 * r, length - 8)
      .line(0.6 * r, length - 8).line(0.6 * r, length - 7).line(0.85 * r, length - 7).to("output", 0.85 * r, length).line(0, length).close();
    return b.label(section.turned(b), "Housing");
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
