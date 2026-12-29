package materia.machine.component;

import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;

/** Origin of a component's mass and centre of mass estimate. */
enum MassSource {
  Computed(detail:ComponentDetail);
  Declared;

  /**
   * A purchased part's mass: its envelope's volume at an assumed effective density (kg/m³) for its product class
   * (`EffectiveDensities`), not its drawn housing. An authored value, like `Declared`.
   */
  EffectiveDensity(kgPerCubicMetre:Float);

  /**
   * Computed from a simplified solid that stands in for the part's mass (`MachineComponent.massGeometry`), at its
   * material's density, so drawing detail does not move it. An authored model, like `Declared`.
   */
  Modelled;
}

/** Mass in kg, centre in mm, and centroidal inertia in kg mm² in the component frame. */
class MassProperties {
  /** Null when a declared mass has no declared inertia tensor. */
  public final inertia:Null<InertiaTensor>;

  public function new(public final mass:Float, public final centreOfMass:Vector, public final source:MassSource,
      ?inertia:InertiaTensor) {
    this.inertia = inertia;
  }
}
