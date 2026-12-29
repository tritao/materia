package materia.machine.actuator;

typedef Value = {
  final value:Float;
  final basis:Basis;
}

class Values {
  public static function make(value:Float, basis:Basis):Value
    return {value: value, basis: basis};

  static function rank(basis:Basis):Int return switch (basis) {
    case Assumed: 0;
    case Stated: 1;
    case Derived: 2;
    case Measured: 3;
  }

  /** Weakest basis among inputs (Assumed < Stated < Derived < Measured). */
  public static function weakest(bases:Array<Basis>):Basis {
    if (bases.length == 0) return Basis.Derived;
    var result = bases[0];
    var best = rank(result);
    for (i in 1...bases.length) {
      final r = rank(bases[i]);
      if (r < best) {
        result = bases[i];
        best = r;
      }
    }
    return result;
  }

  /** Basis for a model-computed quantity: capped at Derived (even if all inputs
   * are Measured), and weakened to Stated or Assumed when any input carries that basis. */
  public static function derived(value:Float, inputs:Array<Basis>):Value {
    var result = Basis.Derived;
    var best = rank(result);
    for (input in inputs) {
      final r = rank(input);
      if (r < best) {
        result = input;
        best = r;
      }
    }
    return {value: value, basis: result};
  }
}
