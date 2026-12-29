package materia.machine.welding;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A work clamp, the return of the weld circuit: `leadPort` is the inlet the work lead from the power source plugs into, and `contactConnector` is where the clamp meets the work (mate it to the workpiece). */
class WorkReturnFacet implements ComponentFacet {

  public function new(public final leadPort:String, public final contactConnector:String) {}

  public function check(component:MachineComponent):Void {
    component.port(leadPort);
    component.connector(contactConnector);
  }

  public function describe():String return 'work return $leadPort to $contactConnector';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<WorkReturnFacet> {
    for (facet in component.facets()) {
      if (facet is WorkReturnFacet) return facet;
    }
    return null;
  }
}
