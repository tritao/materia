package materia.cad.parametric;

/** One coalesced parameter change in a transaction. */
class ParameterChange {

  public function new(public final parameter:Parameter, public final oldValue:Float, public var newValue:Float) {}
}
