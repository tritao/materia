package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A sensor reading the vacuum at `vacuumPort` out on `signalPort`. */
class VacuumPressureSensorFacet implements ComponentFacet {

  public function new(public final vacuumPort:String, public final signalPort:String) {}

  public function check(component:MachineComponent):Void {
    component.port(vacuumPort);
    component.port(signalPort);
  }

  public function describe():String return 'vacuum sensor $vacuumPort to $signalPort';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<VacuumPressureSensorFacet> {
    for (facet in component.facets()) {
      if (facet is VacuumPressureSensorFacet) return facet;
    }
    return null;
  }
}
