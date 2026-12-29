package materia.machine.motion;

import materia.machine.catalog.CatalogUnits.mm;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** NEMA stepper frames and motors (`steppers.hxon`). */
@:Block("steppers")
@:Labels(0)
struct StepperCatalog {
  public final header:BlockHeader;
  public final frame:Array<StepperFrameBlock>;
  public final motor:Array<StepperMotorBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():StepperCatalog return Embed.hxon<StepperCatalog>("../steppers.hxon");
}

/** A NEMA frame; see `NemaFrameInterface`. */
@:Block("frame")
@:Labels(0)
struct StepperFrameBlock {
  public final header:BlockHeader;
  public final number:Int;
  @:Quantity("length") public final face:Float;
  @:Quantity("length") public final boltSpacing:Float;
  @:Quantity("length") public final pilotDiameter:Float;

  public function definition():NemaFrameInterface return {
    frame: number, face: mm(face), boltSpacing: mm(boltSpacing),
    pilotDiameter: mm(pilotDiameter)
  };
}

/** A stepper motor; see `StepperMotorVariant`. */
@:Block("motor")
@:Labels(1)
struct StepperMotorBlock {
  public final header:BlockHeader;
  public final frame:Int;
  @:Quantity("length") public final bodyFace:Float;
  @:Quantity("length") public final bodyLength:Float;
  @:Quantity("length") public final shaftDiameter:Float;
  @:Quantity("length") public final shaftLength:Float;
  @:Quantity("length") public final pilotHeight:Float;
  public final mountScrew:String;
  public final tappedMount:Bool;
  @:Quantity("length") public final mountHoleDepth:Float;
  @:Quantity("length") public final mountHoleDiameter:Null<Float>;
  public final housingProfile:Null<String>;
  public final rating:Null<StepperRatingRecord>;

  public function definition():StepperMotorVariant return {
    designation: header.labels[0], frame: frame, bodyFace: mm(bodyFace), bodyLength: mm(bodyLength),
    shaftDiameter: mm(shaftDiameter), shaftLength: mm(shaftLength), pilotHeight: mm(pilotHeight),
    mountScrew: mountScrew, tappedMount: tappedMount, mountHoleDepth: mm(mountHoleDepth),
    mountHoleDiameter: mountHoleDiameter == null ? null : mm(mountHoleDiameter), housingProfile: housingProfile
  };
}

/** The electrical ratings of a motor; see `StepperMotorRating`. */
struct StepperRatingRecord {
  @:Quantity("torque") public final holdingTorque:Float;
  @:Quantity("current") public final ratedCurrent:Float;
  public final phaseInductanceH:Float;
  public final rotorInertiaKgM2:Float;
  public final stepAngleDeg:Float;

  public function definition(designation:String):StepperMotorRating return {
    designation: designation, holdingTorque: holdingTorque, ratedCurrent: ratedCurrent,
    phaseInductance: phaseInductanceH, rotorInertia: rotorInertiaKgM2, stepAngle: stepAngleDeg
  };
}
