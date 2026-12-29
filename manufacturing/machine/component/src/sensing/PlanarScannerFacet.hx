package materia.machine.sensing;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** A planar scanner: it sweeps `rayCount` rays round the horizontal plane of its connector `scanConnector` (zero bearing along the connector's +X), seeing out to `maxRangeMeters`, and scans `rateHz` times a second. */
class PlanarScannerFacet implements ComponentFacet {

  public function new(public final scanConnector:String, public final rayCount:Int, public final maxRangeMeters:Float,
      public final rateHz:Float) {}

  public function check(component:MachineComponent):Void {
    component.connector(scanConnector);
    if (rayCount < 2 || !(maxRangeMeters > 0)
      || !(rateHz > 0)) {
      throw 'Planar scanner on "${component.designation}" needs rays, a range and a rate';
    }
  }

  public function describe():String return 'planar scanner $scanConnector $rayCount rays $maxRangeMeters m $rateHz Hz';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<PlanarScannerFacet> {
    for (facet in component.facets()) {
      if (facet is PlanarScannerFacet) return facet;
    }
    return null;
  }
}
