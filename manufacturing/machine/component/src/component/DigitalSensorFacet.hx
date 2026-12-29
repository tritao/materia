package materia.machine.component;

/** Marks a component as a digital field sensor head (reed, presence, scanner, or pressure switch). */
class DigitalSensorFacet implements ComponentFacet {

  public function new(public final kind:String) {}

  public function check(component:MachineComponent):Void {}

  public function describe():String return 'digital sensor $kind';

  public static function of(component:MachineComponent):Null<DigitalSensorFacet> {
    for (facet in component.facets()) {
      if (facet is DigitalSensorFacet) return facet;
    }
    return null;
  }
}
