package robotkit.model;

/** A saved fluid cylinder drive in SI units: shared dimensions and coils, and how its valve meters it. */
@:wire typedef CylinderDriveRecord = {
  @:id(1) var bore:Float;
  @:id(2) var rod:Float;
  @:id(3) var stroke:Float;
  @:id(4) var pressurePa:Float;
  @:id(5) var channelA:String;
  @:id(6) @:optional var channelB:Null<String>;
  @:id(7) var extendSign:Float;
  @:id(8) var control:CylinderControlRecord;
  @:id(9) @:optional var supply:Null<String>;
}

@:wire enum CylinderControlRecord {
  @:id(1) Pneumatic(ratedSpeed:Float, normallyToA:Bool, loadHolding:Null<Bool>);
  /** `retractedPosition` is the joint coordinate at which the cylinder is retracted, in metres. */
  @:id(2) Hydraulic(approachSpeed:Float, workingSpeed:Float, returnSpeed:Float, changePoint:Float,
    retractedPosition:Float);
}
