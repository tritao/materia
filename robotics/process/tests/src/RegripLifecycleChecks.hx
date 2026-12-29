import materia.process.skill.Regrip;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import std.Int64;

/** Deterministic child skills isolate confirmation order and cancellation from physical contact acceptance. */
class RegripLifecycleChecks {
  public static function main():Void run();

  public static function run():Void {
    final events:Array<String> = [];
    final place = RegripChild("place", events);
    final pick = RegripChild("pick", events);
    final action = Regrip(() -> place, () -> pick, () -> events.push("released"), () -> events.push("held"));
    final snapshot = RobotSnapshot("regrip-fixture", Int64.ofInt(0), Int64.ofInt(0), {
      positions: [],
      velocities: [],
      efforts: []
    }, 0, 0);
    action.start();
    _ = action.update(snapshot, 0.01);
    if (events.join(",") != "place" || pick.started) throw "Regrip must not start pickup before confirmed placement";
    place.outcome = Succeeded;
    _ = action.update(snapshot, 0.01);
    if (events.join(",") != "place,released,pick")
      throw "Regrip must observe released stock before constructing pickup";
    pick.outcome = Succeeded;
    final complete = action.update(snapshot, 0.01);
    switch complete {
      case Succeeded:
      case _: throw "Regrip did not finish after confirmed pickup";
    }
    if (events.join(",") != "place,released,pick,held") throw "Regrip completion must publish the confirmed new hold";
    final failedEvents:Array<String> = [];
    final bad = RegripChild("place", failedEvents);
    final unused = RegripChild("pick", failedEvents);
    final failed = Regrip(() -> bad, () -> unused, () -> failedEvents.push("released"),
      () -> failedEvents.push("held"));
    failed.start();
    bad.outcome = Failed("release not confirmed");
    final rejected = failed.update(snapshot, 0.01);
    switch rejected {
      case Failed(reason):
        if (!reason.contains("release not confirmed")) throw "Regrip lost its placement failure diagnosis";
      case _: throw "Regrip accepted a failed placement";
    }
    if (unused.started || failedEvents.join(",") != "place" || !bad.cancelled)
      throw "A failed placement must stop its child without starting pickup or publishing a release";
    final moved:Array<String> = [];
    final deposit = RegripChild("place", moved);
    final transfer = RegripChild("transfer", moved);
    final acquire = RegripChild("pick", moved);
    final routed = Regrip(() -> deposit, () -> acquire, () -> moved.push("released"), () -> moved.push("held"),
      () -> transfer);
    routed.start();
    deposit.outcome = Succeeded;
    _ = routed.update(snapshot, 0.01);
    if (moved.join(",") != "place,released,transfer" || acquire.started || routed.placingStock())
      throw "A supported regrip must release before planning the approach transfer";
    _ = routed.update(snapshot, 0.01);
    if (acquire.started) throw "Pickup must wait for the collision-planned transfer";
    transfer.outcome = Succeeded;
    _ = routed.update(snapshot, 0.01);
    if (moved.join(",") != "place,released,transfer,pick")
      throw "Pickup must observe stock after the completed transfer";
    acquire.outcome = Succeeded;
    final acquired = routed.update(snapshot, 0.01);
    switch acquired {
      case Succeeded:
      case _: throw "Transferred regrip did not confirm its new hold";
    }
    if (moved.join(",") != "place,released,transfer,pick,held") throw "Transferred regrip lost confirmation order";
    final cancelledEvents:Array<String> = [];
    final seat = RegripChild("place", cancelledEvents);
    final move = RegripChild("transfer", cancelledEvents);
    final unusedPickup = RegripChild("pick", cancelledEvents);
    final interrupted = Regrip(() -> seat, () -> unusedPickup, () -> cancelledEvents.push("released"),
      () -> cancelledEvents.push("held"), () -> move);
    interrupted.start();
    seat.outcome = Succeeded;
    _ = interrupted.update(snapshot, 0.01);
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

  public function new(final name:String, final events:Array<String>) {}

  public function start():Void {
    started = true;
    events.push(name);
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return outcome;

  public function cancel():Void cancelled = true;

  public function status():SkillStatus return started ? outcome : Idle;

  public function result():Null<SkillResult> return null;
}
