package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A valve switching vacuum on the signal at `controlPort`. */
class VacuumValveFacet implements ComponentFacet {

  public function new(public final controlPort:String) {}

  public function check(component:MachineComponent):Void {
    component.port(controlPort);
  }

  public function describe():String return 'vacuum valve at $controlPort';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<VacuumValveFacet> {
    for (facet in component.facets()) {
      if (facet is VacuumValveFacet) return facet;
    }
    return null;
  }
}
