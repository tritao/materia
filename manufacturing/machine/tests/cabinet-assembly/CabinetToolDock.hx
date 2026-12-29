import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Reference open-front collar for a 60 mm changer half. Retention is a dock
 * process input, not gravity/friction qualification. Local +Z enters the tool.
 */
class CabinetToolDock extends MachineComponent {
  static inline final LOWER = 2.0;
  static inline final UPPER = 9.0;
  final profiles:Array<Array<Vector>> = [];
  public function new() {
    super("CABINET-CHANGER-DOCK-60", "Reference changer docking collar", "aluminium 6061", true);
    final pieces:Array<Array<Float>> = [];
    for (i in 0...18) {
      final a = i * Math.PI / 18;
      final b = (i + 1) * Math.PI / 18;
      final points = [
        Vector(30.5 * Math.cos(a), 30.5 * Math.sin(a)),
        Vector(40 * Math.cos(a), 40 * Math.sin(a)),
        Vector(40 * Math.cos(b), 40 * Math.sin(b)),
        Vector(30.5 * Math.cos(b), 30.5 * Math.sin(b))
      ];
      profiles.push(points);
      pieces.push(CollisionHullFacet.prism(points, LOWER, UPPER));
    }
    addFacet(CollisionHullFacet(pieces));
    addConnector("capture", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // The half ring as one section: out along the wide arc, back along the bore.
    final section = [for (piece in profiles) piece[1]];
    section.push(profiles[profiles.length - 1][2]);
    section.push(profiles[profiles.length - 1][3]);
    for (k in 1...profiles.length + 1) section.push(profiles[profiles.length - k][0]);
    final plane = Plane(Vector(0, 0, LOWER), Vector.X(), Vector.Z());
    return b.label(b.extrude(b.polygon(section, plane), UPPER - LOWER), "Collar");
  }
}
