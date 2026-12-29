package materia.motion.robot;

import materia.motion.event.EventValue;
import materia.robot.execution.GearTerm;
import materia.robot.model.RobotModel;

/** Planning mirror of the runtime event protocol. Process speed channels provide master velocity.
    A process spindle's acceleration envelope must be declared explicitly for torque checks.
 */
class GearCheckState {
  public var active:Map<Int, Array<GearTerm>> = Map();
  final staged:Map<Int, Array<GearTerm>> = Map();
  final values:Map<String, Float> = Map();
  final model:RobotModel;
  public function new(model:RobotModel) this.model = model;
  /** Independent planning checkpoint, including an unfinished atomic gear group.
      GearTerm is immutable; maps and their arrays must never be shared. */
  public function copy():GearCheckState {
    final result = GearCheckState(model);
    for (joint => terms in active) result.active.set(joint, terms.copy());
    for (joint => terms in staged) result.staged.set(joint, terms.copy());
    for (channel => value in values) result.values.set(channel, value);
    return result;
  }

  public function observe(channel:String, value:EventValue):Void {
    if (!channel.startsWith("motion.gear/")) {
      if (value is Analog(v)) {
        values.set(channel, v);
      }
      return;
    }
    final follower = (switch Int.parse(channel.removePrefix("motion.gear/").trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (follower == null || follower < 0 || follower >= model.joints.length) throw 'Invalid gear channel $channel';
    switch value {
      case Process(command, argument):
        switch command {
          case "gear.release":
            active.remove(follower);
            staged.remove(follower);
          case "gear.begin":
            staged.set(follower, []);
          case "gear.engage":
            final terms = staged.get(follower);
            if (terms == null || terms.length == 0) throw "Gear engagement has no staged masters";
            active.set(follower, terms.copy());
            staged.remove(follower);
            final visiting:Array<Int> = [];
            final visited:Array<Int> = [];
            for (joint in active.keys()) visit(joint, visiting, visited);
          case "gear.loop":
            if (!staged.exists(follower)
              || !Math.isFinite(argument) || argument <= 0 || argument > 1000000) {
              throw "Invalid gear loop rate";
            }
          case "gear.quantum":
            final terms = staged.get(follower);
            if (terms == null || terms.length == 0) throw "Gear quantum has no term";
            final t = terms.pop();
            if (t == null) throw "Gear quantum has no term";
            terms.push(GearTerm(t.master, t.ratio, t.latencyNs, argument, t.extrapolate));
          case _:
            final fields = command.split("/");
            final terms = staged.get(follower);
            if (fields.length != 4
              || fields[0] != "gear.term" || terms == null || terms.length >= 8) {
              throw "Invalid gear term event";
            }
            final master = (switch Int.parse(fields[1].trim()) {
              case Ok(v): v;
              case Err(_): null;
            });
            final latency = (switch Int.parse(fields[2].trim()) {
              case Ok(v): v;
              case Err(_): null;
            });
            final predict = (switch Int.parse(fields[3].trim()) {
              case Ok(v): v;
              case Err(_): null;
            });
            if (master == null || latency == null || predict == null || master >= model.joints.length
              || master == follower || (predict != 0 && predict != 1)) {
              throw "Invalid gear term inputs";
            }
            for (term in terms) {
              if (term.master == master) throw "Duplicate gear master";
            }
            terms.push(GearTerm(master, argument, latency, 0, predict == 1));
        }
      case _:
        throw "Electronic gearbox requires process events";
    }
  }
  function visit(joint:Int, visiting:Array<Int>, visited:Array<Int>):Void {
    if (visiting.contains(joint)) throw 'Electronic gearbox cycle at ${model.joints[joint].id}';
    if (visited.contains(joint)) return;
    visiting.push(joint);
    final terms = active.get(joint);
    if (terms != null) {
      for (term in terms) visit(term.master, visiting, visited);
    }
    visiting.pop();
    visited.push(joint);
  }
  /** Null for an ordinary trajectory master; process speed is in joint SI units. */
  public function processVelocity(joint:Int):Null<Float> {
    for (actuator in model.actuators) {
      final process = actuator.processVelocity;
      final installed = switch actuator.transmission {
        case SimpleTransmission(id, _, _):
          id;
      };
      if (process == null || installed != model.joints[joint].id) continue;
      final speed = values.get(process.speedChannel);
      final direction = values.get(process.directionChannel);
      if (speed == null || direction
        == null) {
        throw 'Electronic gear master ${model.joints[joint].id} needs programmed process speed and direction';
      }
      return speed * direction * process.radiansPerSpeedUnit;
    }
    return null;
  }
}
