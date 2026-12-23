package materia.hardware;

/**
 * A double-acting fluid cylinder: dimensions in the caller's length unit (assembly unit or SI metres),
 * gauge pressure in Pa, its valve's coil channels, and the supply occurrence that feeds it.
 * `control` says how the valve meters it.
 */
@:wire typedef CylinderDriveSpec = {
  @:id(1) var bore:Float;
  @:id(2) var rod:Float;
  @:id(3) var stroke:Float;
  @:id(4) var pressurePa:Float;
  @:id(5) var channelA:String;
  @:id(6) @:optional var channelB:Null<String>;
  @:id(7) var extendSign:Float;
  @:id(8) var control:CylinderControlSpec;
  /** The occurrence of the fluid supply that feeds the valve. */
  @:id(9) var supply:String;
}

@:wire enum CylinderControlSpec {
  /**
   * Compressed air through a directional valve at a rated speed (length units/s). With one coil the valve
   * returns to A when `normallyToA`, otherwise to B. When `loadHolding` is true, dual cross-piloted 3:1
   * non-return checks retain cylinder-port pressure on supply loss.
   */
  @:id(1) Pneumatic(ratedSpeed:Float, normallyToA:Bool, loadHolding:Null<Bool>);
  /**
   * Oil through a closed-centre valve, both coils required: approach speed up to `changePoint` (extension from
   * the retracted datum), then working speed; return speed back. Both coils off, or both on, close the centre.
   */
  @:id(2) Hydraulic(approachSpeed:Float, workingSpeed:Float, returnSpeed:Float, changePoint:Float);
}
