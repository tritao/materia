import materia.cad.threads.Threads;
import materia.machine.component.CollisionHullFacet;
import materia.machine.screwdriving.Fastenings;

/** Real product discovery, including the formerly untyped cover bosses. */
class ClosureDesignTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    final product = CabinetProduct();
    final found = Fastenings.find(product.assembly()).require();
    check(found.length == 20, "Finished cabinet needs all twenty actual discovered fastenings");
    final seen:Map<String, Bool> = [];
    for (joint in found) {
      final screw = joint.screw.member;
      check(!seen.exists(screw), "A product screw must have exactly one thread owner");
      seen.set(screw, true);
      final expected = if ((screw).startsWith("plate-")) "plate-support"
        + screw.removePrefix("plate-screw") else if ((screw).startsWith("cover-")) "cover-boss"
        + screw.removePrefix("cover-screw") else (screw).replace("-screw", "-support");
      check(joint.threaded.member == expected && Math.abs(joint.engagementLength - 9) < 1e-6,
        "Every M3 screw must engage its own named support for 9 mm: " + screw + " -> " + joint.threaded.member
        + " expected " + expected);
    }
    for (i in 1...5) {
      check(seen.exists('plate-screw$i') && seen.exists('cover-screw$i'), "Both closure phases need all four screws");
      final component = product.member('cover-boss$i').component;
      final part = component.geometry();
      {
        defer part.close();
        final thread = Threads.of(part);
        check(thread.length == 1 && Math.abs(thread[0].length - 10) < 1e-6,
          "A long cover boss must expose only its top 10 mm as thread");
        check(Math.abs(part.volume() - Math.PI * (16 - 1.25 * 1.25) * 118) < 1e-5,
          "Boss CAD must keep its full through bore and agree with collision material");
      }
      check(CollisionHullFacet.of(component) != null,
        "Cover boss must retain authored bore-preserving collision solids");
    }
    println("Closure CAD: all twenty unique fastenings, correct support identities, 9 mm engagement and 10 mm top threads in through-bored cover bosses passed.");
  }
}
