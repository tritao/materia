package processkit.foam;

/** Lumped wire properties. SI units; resistance is at referenceCelsius. */
class WireThermalSpec {
  public final name:String;
  public final resistance:Float;
  public final coefficient:Float;
  public final capacity:Float;
  public final loss:Float;
  public final referenceCelsius:Float;

  public function new(name:String,
      resistance:Float,
      coefficient:Float,
      capacity:Float,
      loss:Float,
      referenceCelsius:Float = 20) {
    if (name == "") throw "A wire needs a name";
    for (value in [resistance, capacity, loss]) {
      if (!(value > 0) || !Math.isFinite(value)) throw "Wire resistance, capacity and loss must be positive";
    }
    if (!Math.isFinite(coefficient) || coefficient < 0 || !Math.isFinite(referenceCelsius))
      throw "Invalid wire resistance law";
    this.name = name;
    this.resistance = resistance;
    this.coefficient = coefficient;
    this.capacity = capacity;
    this.loss = loss;
    this.referenceCelsius = referenceCelsius;
  }

  public function ohms(celsius:Float):Float return resistance * (1 + coefficient * (celsius - referenceCelsius));

  public function timeConstant():Float return capacity / loss;
}
