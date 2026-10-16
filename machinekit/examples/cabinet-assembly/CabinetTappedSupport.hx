import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.threads.ThreadSpec;
import cadkit.threads.Threads;
import machinekit.component.ComponentDetail;
import machinekit.component.Solids;
import machinekit.standard.SocketHeadCapScrew;

/** The concept's 10 mm M3 support, with a named internal thread for CAD discovery.
 * This declares design intent; it does not establish installation or torque limits.
 */
class CabinetTappedSupport extends CabinetParts {
  public final thread:ThreadSpec;
  final tapDrill:Float;

  public function new(screw:SocketHeadCapScrew) {
    if (screw == null || screw.thread.majorDiameter != 3 || screw.spec.tapDrill != 2.5)
      throw "The cabinet support requires its M3 screw and 2.5 mm tap drill";
    super("spacer","CUSTOM-M3-SPACER-10",8,8,10);
    thread=screw.thread.mating(); tapDrill=screw.spec.tapDrill;
  }

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var body=Part.cylinderSpan(width/2,0,height);
    return Solids.building([body],tracked -> {
      var tap=Threads.tappedBore(thread,tapDrill,height); tracked.push(tap);
      var placed=tap.translated(new Vector(0,0,height)); tracked.push(placed);
      tap.close();
      return Solids.named(Solids.cut(body,[placed]),"spacer");
    });
  }
}
