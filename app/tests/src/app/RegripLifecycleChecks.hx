package app;

import processkit.skill.Regrip;
import robotkit.core.RobotSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import std.Int64;

/** Deterministic child skills isolate confirmation order and cancellation from physical contact acceptance. */
class RegripLifecycleChecks {
  public static function main():Void run();

  public static function run():Void {
    var events:Array<String> = [], place = new RegripChild("place", events), pick = new RegripChild("pick", events);
    var action = new Regrip(() -> place, () -> pick, () -> events.push("released"), () -> events.push("held"));
    var snapshot = new RobotSnapshot("regrip-fixture", Int64.ofInt(0), Int64.ofInt(0), [], [], [], 0, 0);
    action.start();
    var waiting = action.update(snapshot, 0.01);
    if (events.join(",") != "place" || pick.started) throw "Regrip must not start pickup before confirmed placement";
    place.outcome = Succeeded;
    var released = action.update(snapshot, 0.01);
    if (events.join(",") != "place,released,pick")
      throw "Regrip must observe released stock before constructing pickup";
    pick.outcome = Succeeded;
    var complete = action.update(snapshot, 0.01);
    switch complete {
      case Succeeded:
      case _: throw "Regrip did not finish after confirmed pickup";
    }
    if (events.join(",") != "place,released,pick,held") throw "Regrip completion must publish the confirmed new hold";
    var failedEvents:Array<String> = [],
      bad = new RegripChild("place", failedEvents),
      unused = new RegripChild("pick", failedEvents);
    var failed = new Regrip(() -> bad, () -> unused, () -> failedEvents.push("released"),
      () -> failedEvents.push("held"));
    failed.start();
    bad.outcome = Failed("release not confirmed");
    var rejected = failed.update(snapshot, 0.01);
    switch rejected {
      case Failed(reason):
        if (reason.indexOf("release not confirmed") < 0) throw "Regrip lost its placement failure diagnosis";
      case _: throw "Regrip accepted a failed placement";
    }
    if (unused.started || failedEvents.join(",") != "place" || !bad.cancelled)
      throw "A failed placement must stop its child without starting pickup or publishing a release";
    var moved:Array<String> = [],
      deposit = new RegripChild("place", moved),
      transfer = new RegripChild("transfer", moved),
      acquire = new RegripChild("pick", moved);
    var routed = new Regrip(() -> deposit, () -> acquire, () -> moved.push("released"), () -> moved.push("held"),
      () -> transfer);
    routed.start();
    deposit.outcome = Succeeded;
    var deposited = routed.update(snapshot, 0.01);
    if (moved.join(",") != "place,released,transfer" || acquire.started || routed.placingStock())
      throw "A supported regrip must release before planning the approach transfer";
    var travelling = routed.update(snapshot, 0.01);
    if (acquire.started) throw "Pickup must wait for the collision-planned transfer";
    transfer.outcome = Succeeded;
    var positioned = routed.update(snapshot, 0.01);
    if (moved.join(",") != "place,released,transfer,pick")
      throw "Pickup must observe stock after the completed transfer";
    acquire.outcome = Succeeded;
    var acquired = routed.update(snapshot, 0.01);
    switch acquired {
      case Succeeded:
      case _: throw "Transferred regrip did not confirm its new hold";
    }
    if (moved.join(",") != "place,released,transfer,pick,held") throw "Transferred regrip lost confirmation order";
    var cancelledEvents:Array<String> = [],
      seat = new RegripChild("place", cancelledEvents),
      move = new RegripChild("transfer", cancelledEvents),
      unusedPickup = new RegripChild("pick", cancelledEvents);
    var interrupted = new Regrip(() -> seat, () -> unusedPickup, () -> cancelledEvents.push("released"),
      () -> cancelledEvents.push("held"), () -> move);
    interrupted.start();
    seat.outcome = Succeeded;
    var atSeat = interrupted.update(snapshot, 0.01);
    interrupted.cancel();
    if (!move.cancelled || unusedPickup.started || cancelledEvents.join(",") != "place,released,transfer")
      throw "Cancelling a supported transfer must stop motion without starting pickup or publishing a hold";
    println("Regrip release, planned transfer, pickup and cancellation passed");
  }
}

private class RegripChild implements Skill {
  public var started:Bool = false;
  public var cancelled:Bool = false;
  public var outcome:SkillStatus = Running;
  final name:String;
  final events:Array<String>;

  public function new(name:String, events:Array<String>) {
    this.name = name;
    this.events = events;
  }

  public function start():Void {
    started = true;
    events.push(name);
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return outcome;

  public function cancel():Void cancelled = true;

  public function status():SkillStatus return started ? outcome : Idle;

  public function result():Null<SkillResult> return null;
}
