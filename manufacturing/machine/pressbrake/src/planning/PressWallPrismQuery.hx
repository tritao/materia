package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;

/** Exact line/arc wall extrusion against a convex obstacle at any relative orientation. */
class PressWallPrismQuery {
  final sections:PressSectionQuery;
  public function new() {
    sections = PressSectionQuery();
  }
  public function overlap(outline:WallOutline, thickness:Float, placement:Location, obstacle:ConvexPrism):Bool {
    if (!Math.isFinite(thickness) || thickness <= 0) {
      throw SheetDiagnosis("press.wall-query",
        "Wall material needs finite positive thickness");
    }
    // Wall-local X/Y become canonical Y/Z without changing the exact outline. Its
    // normal becomes X; clip the obstacle to the physical [-thickness, 0] extrusion.
    final axes = Location(Plane(Vector(), Vector(0, 1, 0), Vector(1, 0, 0)));
    final mapped = obstacle.placed(axes.compose(placement.inverse()));
    final section = PressPrismSection.of(mapped, -thickness, 0);
    return section != null && sections.overlap(outline, section);
  }
}
