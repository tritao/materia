package materia.cad.parametric;

import std.Observable;

/** Validated scalar parameter owned by one feature. */
class Parameter implements Observable {
  public final kind:String;

  private var registered:Bool;

  public function new(private final owner:Feature,
      public final name:String,
      public private(set) var value:Float,
      public final minimum:Float,
      public final integer:Bool = false,
      public final maximum:Float = Math.POSITIVE_INFINITY,
      kind:String = ParameterKind.Scalar) {
    this.kind = ParameterKind.validate(kind);
    registered = true;
    validateBounds(this.name, value, this.minimum, this.maximum, this.integer);
    owner.registerParameter(this);
  }

  public function set(next:Float):Void {
    ensureRegistered();
    validate(next);
    if (owner.document != null && owner.document.setNamedParameter(this, next)) return;
    if (next == value) return;

    final previous = value;
    value = next;
    owner.parameterChanged(this, previous);
  }

  /** Internal undo/redo path; does not create another history record. */
  public function restore(next:Float):Void {
    ensureRegistered();
    validate(next);
    if (next == value) return;
    value = next;
    owner.parameterRestored(this);
  }

  @:borrowed public function ownerFeature():Feature {
    return owner;
  }

  public function setRegistered(value:Bool):Void {
    registered = value;
  }

  public function isRegistered():Bool {
    return registered;
  }

  public function validateValue(value:Float):Void {
    validate(value);
  }

  private static function validateBounds(name:String,
      candidate:Float,
      minimum:Float,
      maximum:Float,
      integer:Bool):Void {
    if (!Math.isFinite(candidate) || candidate
      <= minimum) {
      throw ParametricError(name + " must be finite and greater than " + '$minimum');
    }
    if (candidate > maximum) throw ParametricError(name + " must not exceed " + '$maximum');
    if (integer && candidate != candidate.toInt()) throw ParametricError(name + " must be an integer");
  }

  private function validate(candidate:Float):Void {
    validateBounds(name, candidate, minimum, maximum, integer);
  }

  private function ensureRegistered():Void {
    if (!registered) throw ParametricError("feature parameter is no longer active: " + name);
  }
}
