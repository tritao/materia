package materia.machine.component;

/**
 * Marks a precision component (such as a linear rail or rotary table housing) that must mount on a cast-in steel
 * insert rather than directly on a mineral-casting body.
 */
class PrecisionMountFacet implements ComponentFacet {
  public function new() {}

  public function check(component:MachineComponent):Void {}

  public function describe():String return "precision mount";

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<PrecisionMountFacet> {
    for (facet in component.facets()) {
      if (facet is PrecisionMountFacet) return facet;
    }
    return null;
  }
}
