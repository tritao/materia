import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/** Reference open-front collar for a 60 mm changer half. Retention is a dock
 * process input, not gravity/friction qualification. Local +Z enters the tool.
 */
class CabinetToolDock extends MachineComponent {
  static inline final LOWER = 2.0;
  static inline final UPPER = 9.0;
  final profiles:Array<Array<Vector>> = [];
  public function new() {
    super("CABINET-CHANGER-DOCK-60", "Reference changer docking collar", "aluminium 6061", true);
    var pieces:Array<Array<Float>> = [];
    for (i in 0...18) {
      var a = i * Math.PI / 18, b = (i + 1) * Math.PI / 18;
      var points = [
        new Vector(30.5 * Math.cos(a), 30.5 * Math.sin(a)),
        new Vector(40 * Math.cos(a), 40 * Math.sin(a)),
        new Vector(40 * Math.cos(b), 40 * Math.sin(b)),
        new Vector(30.5 * Math.cos(b), 30.5 * Math.sin(b))
      ];
      profiles.push(points);
      pieces.push(CollisionHullFacet.prism(points, LOWER, UPPER));
    }
    addFacet(new CollisionHullFacet(pieces));
    addConnector("capture", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part
    return Solids.union([for (profile in profiles) Part.prism(profile, LOWER, UPPER)]);
}
