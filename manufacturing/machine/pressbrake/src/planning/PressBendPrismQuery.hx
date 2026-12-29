package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Bend;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;

/** Exact uncut bend material against a convex obstacle, for any bend-axis direction. */
class PressBendPrismQuery {
  final sections:PressSectionQuery;

  /** Puts the bend axis on X; the zone alone fixes this frame, so its material sections are a function of the zone. */
  public static function canonicalFrame(zone:BendZone):Location
    return Location(Plane(Vector(), Vector(0, 1, 0), Vector(0, 0, -1)))
      .compose(zone.frame.inverse());

  public function new() {
    sections = PressSectionQuery();
  }

  /**
   * Null requires a query retaining the cut's along-axis variation. The obstacle must be exact material. `sections`
   * are this bend's material sections in its canonical frame when already known, as a stroke pose caches them.
   */
  public function overlap(record:Bend,
      zone:BendZone,
      placement:Location,
      obstacle:ConvexPrism,
      ?sections:Array<WallOutline>):Null<Bool> {
    if (record.id != zone.id) {
      throw SheetDiagnosis("press.bend-query",
        "Bend record and evaluated zone must have the same identity");
    }
    if (record.hasCuts()) return null;
    // Put the bend axis on X. Its material cap is constant along that axis, so projecting
    // the obstacle after clipping to the finite extrusion preserves existence of overlap.
    final canonical = canonicalFrame(zone);
    final mapped = obstacle.placed(canonical.compose(placement.inverse()));
    final obstacleSection = PressPrismSection.of(mapped, 0, zone.width);
    if (obstacleSection == null) return false;
    final material = sections ?? PressBendSection.of(record, zone, canonical, 0, zone.width);
    if (material == null) {
      throw SheetDiagnosis("press.bend-query",
        "Canonical bend axis did not align with the extrusion",
        ["bend:" + record.id]);
    }
    for (section in material) {
      if (this.sections.overlap(section, obstacleSection)) return true;
    }
    return false;
  }
}
