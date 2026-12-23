package processkit.skill;

import robotkit.core.RobotSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;

/** Release onto a support before observing and contacting the next grip. Each child confirms its tool state. */
class Regrip implements Skill {
  final place:Void->Skill;
  final pick:Void->Skill;
  final placed:Void->Void;
  final picked:Void->Void;
  final reposition:Null<Void->Skill>;
  final lifecycle:SkillLifecycle = new SkillLifecycle();
  var active:Null<Skill> = null;
  var placing:Bool = true;
  var transferring:Bool = false;

  public function new(place:Void->Skill,
      pick:Void->Skill,
      placed:Void->Void,
      picked:Void->Void,
      ?reposition:Void->Skill) {
    if (place == null || pick == null || placed == null || picked == null)
      throw "Regrip requires supported placement, observed pickup and confirmed-state callbacks";
    this.place = place;
    this.pick = pick;
    this.placed = placed;
    this.picked = picked;
    this.reposition = reposition;
  }

  public function start():Void {
    lifecycle.begin();
    placing = true;
    transferring = false;
    active = null;
    try begin(place) catch (failure:Exception) fail('$failure');
  }

  function begin(factory:Void->Skill):Void {
    var child = factory();
    if (child == null) throw "Regrip factory returned no handling skill";
    active = child;
    child.start();
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      var child = active;
      if (child == null) throw "Regrip lost its active handling operation";
      switch child.update(snapshot, durationSeconds) {
        case Succeeded:
          active = null;
          if (placing) {
            placed();
            placing = false;
            var move = reposition;
            if (move == null) begin(pick);
            else {
              transferring = true;
              begin(move);
            }
          } else if (transferring) {
            transferring = false;
            begin(pick);
          } else {
            picked();
            lifecycle.succeed("stock regripped from its observed support pose");
          }
        case Failed(reason):
          fail((placing ? "regrip placement: " : transferring ? "regrip transfer: " : "regrip pickup: ") + reason);
        case Cancelled:
          cancel();
        case _:
      }
    } catch (failure:Exception) fail('$failure');
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    stopChild();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();

  public function result():Null<SkillResult> return lifecycle.result();

  /** A deliberate tool release belongs only to the active supported-placement child. */
  public function placingStock():Bool return lifecycle.isRunning() && placing;

  function stopChild():Void {
    var child = active;
    active = null;
    if (child != null) child.cancel();
  }

  function fail(reason:String):Void {
    try stopChild() catch (cleanup:Exception) {
      reason += "; stopping the child failed: " + '$cleanup';
    }
    lifecycle.fail(reason);
  }
}
