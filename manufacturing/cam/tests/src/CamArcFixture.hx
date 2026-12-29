import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.tool.Tool;

/** A pocket in a polygonized circle is cut as arcs, as the circle was drawn. */
class CamArcFixture {
  public static function run(check:(Bool, String) -> Void):Void {
    // A 20 mm circle as CAD edges sample it: vertices on the circle, chords within 20 µm.
    final circle = CamContour([for (k in 0...128) Vec3(0.03 + 0.01 * Math.cos(2 * Math.PI * k / 128),
      0.03 + 0.01 * Math.sin(2 * Math.PI * k / 128),
      0.0)]);
    final tool = Tool(4, 0.0, 0.006);
    function pocket(arcTolerance:Float) return CamJob(0.005,
      10000, Vec3(0.03, 0.03, 0.02), 0.0, arcTolerance).pocket(circle,
      tool,
      -0.002,
      0.005,
      0.002,
      0.002,
      {plungeFeed: 0.001}).finish();
    final lines = pocket(0.0);
    final arcs = pocket(0.00002);
    var arcMoves = 0;
    final radii:Array<Float> = [];
    for (op in arcs.ops) {
      if (op is Move(Cut, Arc(center, radius, _, sweep), _, _, _)) {
        arcMoves++;
        radii.push(Math.fround(radius * 1e6) / 1e3);
        check(center.distanceTo(Vec3(0.03, 0.03, center.z)) < 1e-9, "each pocket ring is centred on the circle");
        check(Math.abs(Math.abs(sweep) - 2 * Math.PI) < 1e-9, "each pocket ring is one full arc");
      }
    }
    check(arcMoves >= 2 && arcs.ops.length * 10 < lines.ops.length,
      'pocket rings become arcs: ${arcs.ops.length} operations against ${lines.ops.length}, radii $radii mm');
    final machine = CamTestRig();
    machine.toolLibrary.set(tool);
    final gcode = machine.export(arcs, CamTestSetup.standard());
    check(gcode.contains("G2 ") || gcode.contains("G3 "), "arcs reach the G-code as G2/G3");
    final imported = machine.compileDetailed(gcode, Vec3(0.03, 0.03, 0.02));
    check(imported.diagnostics.length == 0 && imported.program.ops.length == arcs.ops.length,
      'arc G-code round trips: ${imported.diagnostics}');
    for (index in 0...arcs.ops.length) {
      switch [arcs.ops[index], imported.program.ops[index]] {
        case [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
          final arc = switch a {
            case Arc(_, _, _, _):
              true;
            case _:
              false;
          };
          // Import uses the declared initial pose so the Z-only first retract
          // preserves its XY location; arcs also retain their complete length.
          if (arc) {
            check(Math.abs(GeometryTools.length(a) - GeometryTools.length(b)) < 1e-8,
              'arc G-code keeps arc $index');
          }
          else {
            check(GeometryTools.pointAt(a,
              GeometryTools.length(a)).distanceTo(GeometryTools.pointAt(b, GeometryTools.length(b))) < 1e-8,
              'arc G-code keeps move $index end');
          }
        case _:
      }
    }
  }
}
