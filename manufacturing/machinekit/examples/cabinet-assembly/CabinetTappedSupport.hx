import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.threads.ThreadSpec;
import cadkit.threads.Threads;
import machinekit.component.ComponentDetail;
import machinekit.component.Solids;
import machinekit.standard.SocketHeadCapScrew;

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

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var body = Part.cylinderSpan(width / 2, 0, height);
    return Solids.building([body], tracked -> {
      // Long cover bosses retain the through bore, but only their top 10 mm
      // declares thread engagement; a 118 mm boss is not a 118 mm deep tap.
      if (height > 10) {
        var bore = Part.cylinderSpan(tapDrill / 2, -1, height - 10);
        tracked.push(bore);
        var drilled = Solids.cut(body, [bore]);
        tracked.push(drilled);
        body.close();
        body = drilled;
      }
      var tap = Threads.tappedBore(thread, tapDrill, Math.min(height, 10));
      tracked.push(tap);
      var placed = tap.translated(new Vector(0, 0, height));
      tracked.push(placed);
      tap.close();
      return Solids.named(Solids.cut(body, [placed]), "spacer");
    });
  }
}
