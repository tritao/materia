package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A suction contact: vacuum at `vacuumPort` holds work against `contactConnector`. */
class SuctionFacet implements ComponentFacet {
  /** Sealed area in mm², when known. */
  public final effectiveAreaMm2:Null<Float>;
  /** Rated tilting moment in N m, when known. */
  public final ratedMomentNm:Null<Float>;

  public function new(effectiveAreaMm2:Null<Float>,
      ratedMomentNm:Null<Float>,
      public final vacuumPort:String,
      public final contactConnector:String) {
    this.effectiveAreaMm2 = effectiveAreaMm2;
    this.ratedMomentNm = ratedMomentNm;
  }

  public function check(component:MachineComponent):Void {
    component.port(vacuumPort);
    component.connector(contactConnector);
  }

  public function describe():String return 'suction $effectiveAreaMm2 mm² $ratedMomentNm N m, $vacuumPort to $contactConnector';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<SuctionFacet> {
    for (facet in component.facets()) {
      if (facet is SuctionFacet) return facet;
    }
    return null;
  }
}
