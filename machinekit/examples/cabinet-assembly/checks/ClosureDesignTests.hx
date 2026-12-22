import cadkit.threads.Threads;
import machinekit.component.CollisionHullFacet;
import machinekit.screwdriving.Fastenings;

/** Real product discovery, including the formerly untyped cover bosses. */
class ClosureDesignTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var product = new CabinetProduct(), found = Fastenings.find(product.assembly()).require();
    check(found.length == 20, "Finished cabinet needs all twenty actual discovered fastenings");
    var seen:Map<String, Bool> = [];
    for (joint in found) {
      var screw = joint.screw.member;
      check(!seen.exists(screw), "A product screw must have exactly one thread owner");
      seen.set(screw, true);
      var expected = (screw).startsWith("plate-") ? "plate-support" + screw.substr(11) : (screw).startsWith("cover-")
        ? "cover-boss" + screw.substr(11) : (screw).replace("-screw", "-support");
      check(joint.threaded.member == expected && Math.abs(joint.engagementLength - 9) < 1e-6,
        "Every M3 screw must engage its own named support for 9 mm: " + screw + " -> " + joint.threaded.member
        + " expected " + expected);
    }
    for (i in 1...5) {
      check(seen.exists('plate-screw$i') && seen.exists('cover-screw$i'), "Both closure phases need all four screws");
      var component = product.member('cover-boss$i').component, part = component.geometry();
      try {
        var thread = Threads.of(part);
        check(thread.length == 1 && Math.abs(thread[0].length - 10) < 1e-6,
          "A long cover boss must expose only its top 10 mm as thread");
        check(Math.abs(part.volume() - Math.PI * (16 - 1.25 * 1.25) * 118) < 1e-5,
          "Boss CAD must keep its full through bore and agree with collision material");
        part.close();
      } catch (error:Exception) {
        part.close();
        throw error;
      }
      check(CollisionHullFacet.of(component) != null,
        "Cover boss must retain authored bore-preserving collision solids");
    }
    println("Closure CAD: all twenty unique fastenings, correct support identities, 9 mm engagement and 10 mm top threads in through-bored cover bosses passed.");
  }
}
