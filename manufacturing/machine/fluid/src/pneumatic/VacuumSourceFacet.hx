package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A vacuum source delivering up to `ratedVacuumKpa` at `outputPort`. */
class VacuumSourceFacet implements ComponentFacet {

  public function new(public final ratedVacuumKpa:Null<Float>, public final outputPort:String) {}

  public function check(component:MachineComponent):Void {
    component.port(outputPort);
  }

  public function describe():String return 'vacuum source $ratedVacuumKpa kPa at $outputPort';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<VacuumSourceFacet> {
    for (facet in component.facets()) {
      if (facet is VacuumSourceFacet) return facet;
    }
    return null;
  }
}
