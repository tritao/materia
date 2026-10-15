import robotkit.skill.Skill;
import robotkit.skill.SkillStatus;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.ContactLoadLimits;
import robotkit.skill.ContactGuardedSkill;
import robotkit.skill.ContactGuardedSkill.ContactLoadObservation;
import robotkit.core.RobotSnapshot;
import haxe.Int64;

private class GuardChild implements Skill {
  public var starts = 0;
  public var updates = 0;
  public var cancels = 0;
  public var finish = false;
  final lifecycle = new SkillLifecycle();
  public function new() {}
  public function start():Void {starts++; lifecycle.begin();}
  public function update(snapshot:RobotSnapshot, dt:Float):SkillStatus {updates++; if (finish) lifecycle.succeed("done"); return status();}
  public function cancel():Void {cancels++; lifecycle.cancel();}
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

class ContactGuardTests {
  static function check(ok:Bool, message:String):Void {if (!ok) throw message;}
  static function failed(skill:Skill):Bool return switch skill.status() {case Failed(_): true; case _: false;};
  public static function run():Void {
    var snapshot = new RobotSnapshot("guard", Int64.ofInt(0), Int64.ofInt(0), [], [], [], 0, 0);
    var time = 0.0;
    var observation:ContactLoadObservation = {timeSeconds: 0, available: true, largestPairLoadN: 10, netForceN: 1, torqueNm: 0.1};
    var child = new GuardChild(), limits = new ContactLoadLimits(60, 8, 0.5, 0.03);
    function fresh():Void {time += 0.01; observation.timeSeconds = time;}
    function guard():ContactGuardedSkill return new ContactGuardedSkill(child, limits, () -> observation, () -> time);
    var active = guard(); active.start();
    check(child.starts == 1, "Valid initial feedback should start the child");
    active.update(snapshot, 0.01);
    check(child.updates == 0, "The start observation must not advance the child twice");
    fresh(); active.update(snapshot, 0.01);
    check(child.updates == 1, "Fresh feedback should advance the child");
    fresh(); observation.largestPairLoadN = 61; active.update(snapshot, 0.01);
    check(failed(active) && child.cancels == 1 && child.updates == 1, "Overload must stop before another child command");
    active.update(snapshot, 0.01);
    check(child.cancels == 1, "A terminal guard must not issue another stop");
    for (mode in ["unavailable", "nan", "negative", "future", "stale", "net", "torque"]) {
      child = new GuardChild(); time = 1;
      observation = {timeSeconds: 1, available: true, largestPairLoadN: 10, netForceN: 1, torqueNm: 0.1};
      switch mode {
        case "unavailable": observation.available = false;
        case "nan": observation.netForceN = Math.NaN;
        case "negative": observation.largestPairLoadN = -1;
        case "future": observation.timeSeconds = 1.1;
        case "stale": observation.timeSeconds = 0.9;
        case "net": observation.netForceN = 9;
        case "torque": observation.torqueNm = 0.6;
      }
      active = guard(); active.start();
      check(failed(active) && child.starts == 0, '$mode feedback must prevent the first command');
    }
    child = new GuardChild(); time = 1;
    observation = {timeSeconds: 1, available: true, largestPairLoadN: 0, netForceN: 0, torqueNm: 0};
    active = guard(); active.start();
    for (_ in 0...5) active.update(snapshot, 0.01);
    check(failed(active) && child.updates == 0 && child.cancels == 1, "Frozen source and control clocks must not fake fresh feedback");
    child = new GuardChild(); active = guard(); active.start();
    fresh(); active.update(snapshot, 0.01); time -= 0.005; observation.timeSeconds = time; active.update(snapshot, 0.01);
    check(failed(active) && child.cancels == 1, "A backwards clock must stop the child");
    child = new GuardChild(); child.finish = true; active = guard(); active.start(); fresh(); active.update(snapshot, 0.01);
    check(active.status() == Succeeded && child.updates == 1 && child.cancels == 0, "Only the child's verified success should finish the guard");
    Sys.println("Contact guard: overload, feedback freshness/availability, command ordering and lifecycle passed.");
  }
}
