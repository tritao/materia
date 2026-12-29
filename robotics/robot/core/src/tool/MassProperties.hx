package materia.robot.tool;

import materia.robot.spatial.Inertia3;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Mass, centre and optional centroidal inertia in one stated frame. */
class MassProperties {
  public final inertia:Null<Inertia3>;

  public function new(public final massKg:Float, public final centerOfMass:Vec3, ?inertia:Inertia3) {
    if (!Math.isFinite(massKg) || massKg < 0) throw "Mass properties require non-negative mass and a centre";
    this.inertia = inertia;
  }

  public static function zero():MassProperties return MassProperties(0.0, Vec3.zero(), Inertia3.zero());

  public function transformed(parent_T_local:Transform3):MassProperties {
    return MassProperties(massKg,
      parent_T_local.transformPointVec(centerOfMass),
      inertia?.rotated(parent_T_local.rotation()));
  }

  /** Combine two masses expressed in the same frame via the parallel-axis theorem. */
  public function combined(other:MassProperties):MassProperties {
    if (other == null) throw "Mass combination requires another body";
    final total = massKg + other.massKg;
    if (total == 0.0) return zero();
    final centre = centerOfMass.scale(massKg / total).add(other.centerOfMass.scale(other.massKg / total));
    final first = massKg == 0.0 ? Inertia3.zero() : inertia;
    final second = other.massKg == 0.0 ? Inertia3.zero() : other.inertia;
    return MassProperties(total,
      centre,
      (first == null
      || second == null) ? null : first.shifted(massKg, centerOfMass.sub(centre)).add(second.shifted(other.massKg,
      other.centerOfMass.sub(centre))));
  }
}
