package materia.machine.robotics;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A tool changer lock worked through `inletPort`. */
class ChangerLockFacet implements ComponentFacet {

  public function new(public final inletPort:String) {}

  public function check(component:MachineComponent):Void {
    component.port(inletPort);
  }

  public function describe():String return 'changer lock at $inletPort';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<ChangerLockFacet> {
    for (facet in component.facets()) {
      if (facet is ChangerLockFacet) return facet;
    }
    return null;
  }
}
