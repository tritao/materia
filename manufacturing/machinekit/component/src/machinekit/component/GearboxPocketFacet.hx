package machinekit.component;

/** Marks a motor housing that encloses a separate gearbox in a machined pocket of bounded diameter and length. */
class GearboxPocketFacet implements ComponentFacet {
  public final pocketDiameter:Float;
  public final pocketLength:Float;

  public function new(pocketDiameter:Float, pocketLength:Float) {
    this.pocketDiameter = pocketDiameter;
    this.pocketLength = pocketLength;
  }

  public function check(component:MachineComponent):Void {}

  public function describe():String return 'gearbox pocket ${Dimension.format(pocketDiameter)}x${Dimension.format(pocketLength)}';

  public static function of(component:MachineComponent):Null<GearboxPocketFacet> {
    for (facet in component.facets()) {
      if (facet is GearboxPocketFacet) return facet;
    }
    return null;
  }
}
