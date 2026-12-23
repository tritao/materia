package materia.hardware;

/** An engineering assumption attached to the quantity that uses it. */
@:wire typedef QuantityAssumption = {
  @:id(1) var quantity:String;
  @:id(2) var label:String;
}
