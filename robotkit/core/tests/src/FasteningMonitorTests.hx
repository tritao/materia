import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningMonitor;
import robotkit.manipulation.FasteningMonitor.FasteningObservation;
import robotkit.manipulation.FasteningMonitor.FasteningPhase;

/** Observer boundary tests using synthetic observations; separate from physics. */
class FasteningMonitorTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function config():FasteningConfig return {
    pitchM:0.001,advanceM:0.001,depthToleranceM:0.0001,leadToleranceM:0.0001,
    driveSpeedRadps:2,targetTorqueNm:0.1,torqueToleranceNm:0.01,maximumTorqueNm:0.2,
    maximumRundownTorqueNm:0.05,minimumClampN:5,maximumClampN:100,stableSeconds:0.1,
    timeoutSeconds:10,maximumSampleAgeSeconds:0.02,restAngularSpeedRadps:0.01,
    restAxialSpeedMps:0.00001,reverseToleranceRad:0.1
  };
  static function sample(t:Float):FasteningObservation return {sourceClock:"test",fastenerId:"test-screw",timeSeconds:t,present:true,
    angleRad:0,advanceM:0,angularSpeedRadps:0,axialSpeedMps:0,torqueNm:0,clampForceN:0};
  public static function run():Void {
    for (fault in ["stale","future","duplicate","gap","clock","identity","reverse","nonfinite","overclamp","cancel"]) {
      var monitor=new FasteningMonitor(new FasteningPolicy(config()),"test-screw"); monitor.update(sample(0),0);
      var s=sample(0.005);
      switch fault {
        case "stale": monitor.update(s,0.1);
        case "future": monitor.update(s,0);
        case "duplicate": monitor.update(sample(0),0);
        case "gap": monitor.update(sample(0.03),0.03);
        case "clock": s.sourceClock="other"; monitor.update(s,s.timeSeconds);
        case "identity": s.fastenerId="other-screw"; monitor.update(s,s.timeSeconds);
        case "reverse": s.angleRad=-0.2; monitor.update(s,s.timeSeconds);
        case "nonfinite": s.torqueNm=Math.NaN; monitor.update(s,s.timeSeconds);
        case "overclamp": s.clampForceN=101; monitor.update(s,s.timeSeconds);
        case "cancel": monitor.cancel();
      }
      check(monitor.phase == Failed && monitor.update(sample(0.01),0.01) == 0,
        fault+": invalid observations must latch zero drive and prevent completion");
    }
    for (fault in ["pitch","band","clamp","clock"]) {
      var c=config();
      switch fault {
        case "pitch": c.pitchM=Math.NaN;
        case "band": c.maximumTorqueNm=0.1;
        case "clamp": c.minimumClampN=101;
        case "clock": c.maximumSampleAgeSeconds=0.2;
      }
      var refused=false; try new FasteningPolicy(c) catch (_:Dynamic) refused=true;
      check(refused,"Invalid fastening policy accepted: "+fault);
    }
    // A continuous tightening interval starts at the first qualifying sample;
    // the interval before that sample cannot contribute observed stable time.
    var monitor=new FasteningMonitor(new FasteningPolicy(config()),"test-screw");
    var t=0.0;
    monitor.update(sample(t),t);
    for (i in 1...630) {
      t+=0.005; var s=sample(t);
      s.angleRad=Math.min(2*Math.PI,i*0.01); s.advanceM=s.angleRad*0.001/(2*Math.PI);
      s.angularSpeedRadps=2; s.axialSpeedMps=0.001/Math.PI;
      monitor.update(s,t);
    }
    function tightened(t:Float):FasteningObservation {
      var s=sample(t); s.angleRad=2*Math.PI; s.advanceM=0.001; s.torqueNm=0.1; s.clampForceN=20;
      return s;
    }
    t+=0.005; monitor.update(tightened(t),t);
    check(monitor.stableSeconds == 0,"An unobserved interval was credited to tightening");
    for (_ in 0...15) {t+=0.005; monitor.update(tightened(t),t);}
    var interrupted=tightened(t+0.005); t+=0.005; interrupted.torqueNm=0.08; monitor.update(interrupted,t);
    check(monitor.stableSeconds == 0 && monitor.phase == Tightening,"Out-of-band torque retained old stable evidence");
    for (_ in 0...20) {t+=0.005; monitor.update(tightened(t),t);}
    check(monitor.phase == Tightening,"Incomplete continuous tightening accepted");
    for (_ in 0...5) {t+=0.005; monitor.update(tightened(t),t);}
    check(monitor.phase == Stopping,"A stable tightening interval failed to request drive stop");
    t+=0.005; var lost=tightened(t); lost.clampForceN=0;
    check(monitor.update(lost,t) == 0 && monitor.phase == Failed,"Loss of clamp after stopping was accepted");
    Sys.println("Fastening monitor: clock, policy, continuous settling, retained clamp and terminal-state checks passed.");
  }
}
