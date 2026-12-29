import materia.cad.threads.Threads;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewThread;
import materia.machine.standard.HexBolt;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;

/** Component rebuilds attach nominal threads without changing their B-rep envelopes. */
class FastenerThreadTests {
  static function near(a:Float, b:Float):Void {
    if (Math.abs(a - b) > 1e-5) throw 'thread expected $b, got $a';
  }
  public static function main():Void run();
  public static function run():Void {
    final screw = SocketHeadCapScrew.metric("M6", 40);
    final part = screw.geometry();
    final thread = Threads.of(part)[0];
    near(thread.length, screw.threadLength);
    near(thread.frame.origin.z, -(40 - screw.threadLength));
    near(thread.frame.normal.z, -1);
    part.close();
    final tool = screw.tapHole(20);
    final tap = Threads.of(tool)[0];
    near(tap.length, 20);
    near(tap.frame.origin.z, 0);
    if (!tap.attribute.spec.internal || !tap.attribute.spec.matches(screw.thread)) throw "tap thread differs";
    tool.close();
    final bolt = HexBolt.metric("M6", 30).geometry();
    near(Threads.of(bolt)[0].length, 30);
    bolt.close();
    final nut = HexNut.metric("M6").geometry();
    near(Threads.of(nut)[0].length, 5.2);
    nut.close();
    final lead =
      LeadScrew(LeadScrewThread(materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.MetricTrapezoidal, 8,
      2),
      100);
    final shaft = lead.geometry();
    near(Threads.of(shaft)[0].length, 100);
    shaft.close();
    println("Fastener face threads passed");
  }
}
