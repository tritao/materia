package materia.hardware;

import materia.hardware.HardwareAssumption.QuantityAssumption;

/** A derived elastic span or compliance coordinate term. */
@:wire typedef ElasticTermSpec = {
  @:id(1) var joint:String;
  @:id(2) var coefficient:Float;
}

/** Series compliance of one parallel spring, in source-coordinate units per effort. */
@:wire typedef ComplianceSpringSpec = {
  @:id(1) var compliance:Float;
  @:id(2) var coordinates:Array<ElasticTermSpec>;
}

/** One free span's axial spring and displacement coordinates. */
@:wire typedef ElasticSpanSpec = {
  /** Axial force per length unit (N/mm in a millimetre assembly, N/m in SI). */
  @:id(1) var stiffness:Float;
  @:id(2) var terms:Array<ElasticTermSpec>;
}

/** Bounded tooth motion in a joint's coordinate units. */
@:wire typedef ElasticClearanceSpec = {
  @:id(1) var joint:String;
  @:id(2) var allowance:Float;
}

/** One physical elastic network replaces the scalar springs of its listed motion couplings. */
@:wire typedef ElasticNetworkSpec = {
  @:id(1) var id:String;
  @:id(2) var couplings:Array<String>;
  @:id(3) var spans:Array<ElasticSpanSpec>;
  @:id(4) @:optional var assumptions:Array<QuantityAssumption>;
  @:id(5) @:optional var clearances:Array<ElasticClearanceSpec>;
}
