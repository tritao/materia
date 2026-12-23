package processkit.session;

import motionkit.event.EventValue;
import robotkit.core.RobotSnapshot;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;

/** Sets one already-validated robot-owned wire without writing controller internals. */
internal class MissionSignalSkill implements Skill {
  final name:String;
  final value:Bool;
  final write:String->Bool->Void;
  final lifecycle = new SkillLifecycle();

  public function new(name:String, value:Bool, write:String->Bool->Void) {
    this.name = name;
    this.value = value;
    this.write = write;
  }

  public function start():Void {
    lifecycle.begin();
    write(name, value);
    lifecycle.succeed('set $name to $value');
  }

  public function update(_snapshot:RobotSnapshot, _durationSeconds:Float):SkillStatus return lifecycle.status();
  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

/** Waits on a typed cell input using simulation time, not polling count or wall time. */
internal class MissionWaitSkill implements Skill {
  final name:String;
  final expected:Bool;
  final timeout:Float;
  final read:String->Null<EventValue>;
  final lifecycle = new SkillLifecycle();
  var elapsed = 0.0;

  public function new(name:String, expected:Bool, timeout:Float, read:String->Null<EventValue>) {
    this.name = name;
    this.expected = expected;
    this.timeout = timeout;
    this.read = read;
  }

  public function start():Void {
    elapsed = 0.0;
    lifecycle.begin();
  }

  public function update(_snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    switch read(name) {
      case Digital(value) if (value == expected):
        lifecycle.succeed('input $name became $expected');
      case Digital(_):
      case null:
      case _:
        lifecycle.fail('input $name is not digital');
    }
    if (!lifecycle.isRunning()) return lifecycle.status();
    elapsed += durationSeconds;
    if (elapsed >= timeout) lifecycle.fail('timed out waiting for $name to become $expected after $timeout s');
    return lifecycle.status();
  }

  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

/** Applies a simulation-time deadline to one asynchronous handling or motion skill. */
internal class MissionTimedSkill implements robotkit.skill.ResumableSkill {
  final inner:Skill;
  final label:String;
  final timeout:Float;
  final lifecycle = new SkillLifecycle();
  var elapsed = 0.0;

  public function new(inner:Skill, label:String, timeout:Float) {
    this.inner = inner;
    this.label = label;
    this.timeout = timeout;
  }

  public function canResume():Bool return (switch lifecycle.status() {
    case Cancelled:
      true;
    case _:
      false;
  }) && (inner is robotkit.skill.ResumableSkill) && cast(inner, robotkit.skill.ResumableSkill).canResume();

  public function start():Void {
    elapsed = 0.0;
    lifecycle.begin();
    inner.start();
    accept(inner.status());
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    accept(inner.update(snapshot, durationSeconds));
    if (!lifecycle.isRunning()) return lifecycle.status();
    elapsed += durationSeconds;
    if (elapsed >= timeout) {
      inner.cancel();
      lifecycle.fail('$label timed out after $timeout s');
    }
    return lifecycle.status();
  }

  function accept(status:SkillStatus):Void switch status {
    case Succeeded:
      lifecycle.succeed('$label completed');
    case Failed(message):
      lifecycle.fail('$label: $message');
    case Cancelled:
      lifecycle.cancel();
    case Idle:
      lifecycle.fail('$label returned to idle');
    case Running:
  }

  public function cancel():Void {
    if (lifecycle.isRunning()) inner.cancel();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
