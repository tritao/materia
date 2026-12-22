package materia.hardware;

/** How an encoder reports position on the wire: counts since power-up, or absolute position. */
@:wire enum EncoderKindWire {
  @:id(1) Incremental;
  @:id(2) Absolute;
}

/** Canonical @:wire SI encoder specification (counts per radian on turning joints, per metre on sliding joints). */
@:wire typedef EncoderSpec = {
  @:id(1) var id:String;
  @:id(2) var joint:String;
  @:id(3) var kind:EncoderKindWire;
  @:id(4) var countsPerUnit:Float;
  @:id(5) @:optional var index:Null<Bool>;
}

/**
 * Authored assembly encoder on a joint: counts per revolution on a turning joint,
 * per millimetre on a sliding joint.
 */
@:wire typedef AssemblyEncoderSpec = {
  @:id(1) var id:String;
  @:id(2) var joint:String;
  /** "incremental" (quadrature counts from where it was powered up) or "absolute" (the position itself). */
  @:id(3) var kind:String;
  /** Counts per revolution on a turning joint, per millimetre on a sliding joint. */
  @:id(4) var counts:Float;
  /** An index pulse once a revolution on a turning joint, at the reference mark on a sliding one. */
  @:id(5) @:optional var index:Null<Bool>;
}
