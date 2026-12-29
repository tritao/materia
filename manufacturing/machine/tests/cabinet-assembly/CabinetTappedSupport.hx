import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.threads.ThreadSpec;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MountingHoles;
import materia.machine.standard.SocketHeadCapScrew;

/** The concept's M3 support, with a named top thread for CAD discovery.
 * This declares design intent; it does not establish installation or torque limits.
 */
class CabinetTappedSupport extends CabinetParts {
  public final thread:ThreadSpec;
  final tapDrill:Float;

  public function new(screw:SocketHeadCapScrew, height:Float = 10) {
    if (screw == null || screw.thread.majorDiameter != 3 || screw.spec.tapDrill != 2.5)
      throw "The cabinet support requires its M3 screw and 2.5 mm tap drill";
    if (!Math.isFinite(height) || height < 10) throw "Cabinet threaded support needs at least 10 mm of material";
    super("spacer", "CUSTOM-M3-SPACER-" + height, 8, 8, height);
    thread = screw.thread.mating();
    tapDrill = screw.spec.tapDrill;
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var body:Feature = b.label(b.cylinderZ(width / 2, 0, height), "Post");
    // Long cover bosses retain the through bore, but only their top 10 mm
    // declares thread engagement; a 118 mm boss is not a 118 mm deep tap.
    if (height > 10) {
      body = b.label(b.cutAll(body, [b.cylinderZ(tapDrill / 2, -1, height - 10)], ["Bore"]),
        "Bored post");
    }
    return b.label(b.holes(body, [
      MountingHoles.tappedAt("tap", "M3", Math.min(height, 10), 0, 0, height, Vector.Z())
    ]), "Tapped hole");
  }
}
