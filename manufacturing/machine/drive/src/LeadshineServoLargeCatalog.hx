package materia.machine.motion;

import materia.machine.catalog.CatalogUnits.mm;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** Larger Leadshine ELM2 servos (`leadshine-servos.hxon`). */
@:Block("leadshineServos")
@:Labels(0)
struct LeadshineServoLargeCatalog {
  public final header:BlockHeader;
  public final family:Array<LeadshineFamilyBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():LeadshineServoLargeCatalog return Embed.hxon<LeadshineServoLargeCatalog>("../leadshine-servos.hxon");

  /** Every motor without and then with its brake. */
  public static function rows():Array<LeadshineServoSpec> return [
    for (family in builtIn().family) for (motor in family.motor) for (brake in [false, true]) family.definition(motor,
      brake)
  ];
}

/** Motors of one winding, inertia class, voltage and connector, which its designations keep. */
@:Block("family")
@:Labels(1)
struct LeadshineFamilyBlock {
  public final header:BlockHeader;
  public final suffix:String;
  public final windingFrame:String;
  @:Quantity("voltage") public final voltage:Float;
  @:Quantity("length") public final face:Float;
  @:Quantity("length") public final boltCircle:Float;
  @:Quantity("length") public final holeDiameter:Float;
  @:Quantity("length") public final flangeThickness:Float;
  @:Quantity("length") public final pilotDiameter:Float;
  @:Quantity("length") public final pilotHeight:Float;
  @:Quantity("length") public final connectorHeight:Float;
  public final ratedRpm:Float;
  public final motor:Array<LeadshineMotorBlock>;

  public function definition(m:LeadshineMotorBlock, brake:Bool):LeadshineServoSpec {
    final watts = Math.round(m.power);
    return {
      designation: '${header.labels[0]}-${("" + watts).padStart(4, "0")}$windingFrame${brake ? "E" : "F"}$suffix',
      series: "ELM2", brake: brake, watts: watts, voltage: voltage, ratedRpm: ratedRpm, maxRpm: m.maxRpm,
      face: mm(face), bodyLength: mm(brake ? m.brakeLength : m.length), shaftDiameter: mm(m.shaftDiameter),
      shaftLength: mm(m.shaftLength), boltCircle: mm(boltCircle), holeDiameter: mm(holeDiameter),
      flangeThickness: mm(flangeThickness), pilotDiameter: mm(pilotDiameter), pilotHeight: mm(pilotHeight),
      connectorHeight: mm(connectorHeight), keyLength: mm(m.keyLength), keyWidth: mm(m.keyWidth),
      keyHeight: mm(m.keyHeight), keyFloor: mm(m.keyFloor), ratedTorque: m.ratedTorque, peakTorque: m.peakTorque,
      ratedCurrent: m.ratedCurrent, peakCurrent: m.peakCurrent,
      rotorInertia: (brake ? m.brakeInertiaKgCm2 : m.inertiaKgCm2) * 1e-4, mass: brake ? m.brakeMass : m.mass
    };
  }
}

/** One power of a family. 1 kg cm2 is 1e-4 kg m2. */
@:Block("motor")
@:Labels(0)
struct LeadshineMotorBlock {
  public final header:BlockHeader;
  @:Quantity("power") public final power:Float;
  @:Quantity("length") public final length:Float;
  @:Quantity("length") public final brakeLength:Float;
  @:Quantity("length") public final shaftDiameter:Float;
  @:Quantity("length") public final shaftLength:Float;
  @:Quantity("length") public final keyLength:Float;
  @:Quantity("length") public final keyWidth:Float;
  @:Quantity("length") public final keyHeight:Float;
  @:Quantity("length") public final keyFloor:Float;
  @:Quantity("torque") public final ratedTorque:Float;
  @:Quantity("torque") public final peakTorque:Float;
  @:Quantity("current") public final ratedCurrent:Float;
  @:Quantity("current") public final peakCurrent:Float;
  public final maxRpm:Float;
  public final inertiaKgCm2:Float;
  public final brakeInertiaKgCm2:Float;
  @:Quantity("mass") public final mass:Float;
  @:Quantity("mass") public final brakeMass:Float;
}
