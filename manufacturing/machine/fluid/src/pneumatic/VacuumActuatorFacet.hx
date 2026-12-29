package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A part that makes vacuum while `inletPort` is supplied, so switching that supply switches the vacuum. */
class VacuumActuatorFacet implements ComponentFacet {

  public function new(public final inletPort:String) {}

  public function check(component:MachineComponent):Void {
    component.port(inletPort);
  }

  public function describe():String return 'vacuum actuator at $inletPort';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<VacuumActuatorFacet> {
    for (facet in component.facets()) {
      if (facet is VacuumActuatorFacet) return facet;
    }
    return null;
  }
}
