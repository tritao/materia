package materia.machine.component;

/** Raised by components that do not define a shape for mass estimation. */
class NoGeometry extends Exception {

  public function new(public final designation:String) {
    super('Component "$designation" does not define geometry');
  }
}
