package materia.machine.hmi;

import materia.cad.modeling.Footprint;
import materia.cad.modeling.FootprintGeometry;
import materia.cad.modeling.Part;
import materia.cad.modeling.RoundedRectangle;
import materia.machine.component.PanelBoss;
import materia.machine.component.PartRecordings;

/**
 * The panel plate as a solid: a rounded plate with the cutouts of every control and the extra holes of
 * the wheel. Printed on its own it is the layout mock-up: drop the real parts into it. With screw
 * positions (see PendantCase) it also carries M3 counterbored holes for the posts of the shell.
 */
class PanelFacePlate {
  public static inline final CORNER_RADIUS:Float = 8.0;
  public static inline final SCREW_HOLE:Float = 3.4;
  public static inline final COUNTERBORE:Float = 6.2;
  public static inline final COUNTERBORE_DEPTH:Float = 1.8;

  public static function part(face:PanelLayout,
      ?fasteners:Array<{x:Float, y:Float}>, ?extraBosses:Array<PanelBoss>):Part {
    final plate = RoundedRectangle.box(face.width, face.height, CORNER_RADIUS, 0.0, face.thickness);
    final tools:Array<Part> = [];
    defer {
      plate.close();
      for (t in tools) t.close();
    }
    for (c in face.controls) {
      tools.push(FootprintGeometry.solid(c.cutout(), c.x, c.y, -1.0, face.thickness + 1.0));
      for (hole in c.holes()) {
        tools.push(FootprintGeometry.solid(Circle(hole.diameter),
          c.x + hole.x,
          c.y + hole.y,
          -1.0,
          face.thickness + 1.0));
      }
    }
    if (fasteners != null) {
      for (screw in fasteners) {
        tools.push(FootprintGeometry.solid(Circle(SCREW_HOLE), screw.x, screw.y, -1.0, face.thickness + 1.0));
        tools.push(PartRecordings.evaluate(b -> b.cylinderZ(COUNTERBORE / 2,
          face.thickness - COUNTERBORE_DEPTH,
          face.thickness + 1.0,
          screw.x,
          screw.y)));
      }
    }
    // Bosses stand on the plate's back (z below 0) and are fused to it before the holes are cut.
    var raised = plate;
    final bosses:Array<PanelBoss> = extraBosses?.copy() ?? [];
    for (c in face.controls) {
      for (b in c.bosses()) {
        bosses.push({
          x: c.x + b.x,
          y: c.y + b.y,
          diameter: b.diameter,
          height: b.height,
          pilotDiameter: b.pilotDiameter,
          pilotDepth: b.pilotDepth
        });
      }
    }
    for (b in bosses) {
      final boss = PartRecordings.evaluate(doc -> doc.cylinderZ(b.diameter / 2, -b.height, 0.5, b.x, b.y));
      final fused = raised.combine(boss);
      if (raised != plate) raised.close();
      boss.close();
      raised = fused;
      tools.push(PartRecordings.evaluate(doc -> doc.cylinderZ(b.pilotDiameter / 2, -b.height - 1.0,
        -b.height + b.pilotDepth, b.x, b.y)));
    }
    final result = raised.subtractAll(tools);
    if (raised != plate) raised.close();
    return result;
  }
}
