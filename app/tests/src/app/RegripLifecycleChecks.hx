package app;

import haxe.Int64;
import processkit.skill.Regrip;
import robotkit.core.RobotSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;

/** Deterministic child skills isolate confirmation order and cancellation from physical contact acceptance. */
class RegripLifecycleChecks {
  public static function run():Void {
    var events:Array<String> = [], place = new RegripChild("place", events), pick = new RegripChild("pick", events);
    var action = new Regrip(() -> place, () -> pick, () -> events.push("released"), () -> events.push("held"));
    var snapshot = new RobotSnapshot("regrip-fixture", Int64.ofInt(0), Int64.ofInt(0), [], [], [], 0, 0);
    action.start();
    var waiting = action.update(snapshot, 0.01);
    if (events.join(",") != "place" || pick.started) throw "Regrip must not start pickup before confirmed placement";
    place.outcome = Succeeded;
    var released = action.update(snapshot, 0.01);
    if (events.join(",") != "place,released,pick") throw "Regrip must observe released stock before constructing pickup";
    pick.outcome = Succeeded;
    var complete = action.update(snapshot, 0.01);
    switch complete { case Succeeded: case _: throw "Regrip did not finish after confirmed pickup"; }
    if (events.join(",") != "place,released,pick,held") throw "Regrip completion must publish the confirmed new hold";
    var failedEvents:Array<String> = [], bad = new RegripChild("place", failedEvents), unused = new RegripChild("pick", failedEvents);
    var failed = new Regrip(() -> bad, () -> unused, () -> failedEvents.push("released"), () -> failedEvents.push("held"));
    failed.start(); bad.outcome = Failed("release not confirmed");
    var rejected = failed.update(snapshot, 0.01);
    switch rejected {
      case Failed(reason): if (reason.indexOf("release not confirmed") < 0) throw "Regrip lost its placement failure diagnosis";
      case _: throw "Regrip accepted a failed placement";
    }
    if (unused.started || failedEvents.join(",") != "place" || !bad.cancelled)
      throw "A failed placement must stop its child without starting pickup or publishing a release";
    Sys.println("Regrip confirmation order and failed-placement cancellation passed");
  }
}

private class RegripChild implements Skill {
  public var started:Bool = false;
  public var cancelled:Bool = false;
  public var outcome:SkillStatus = Running;
  final name:String;
  final events:Array<String>;
  public function new(name:String, events:Array<String>) { this.name = name; this.events = events; }
  public function start():Void { started = true; events.push(name); }
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return outcome;
  public function cancel():Void cancelled = true;
  public function status():SkillStatus return started ? outcome : Idle;
  public function result():Null<SkillResult> return null;
}
