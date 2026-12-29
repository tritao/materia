package materia.machine.operator;

import materia.machine.operator.wire.ConfigKind;
import materia.machine.operator.wire.PendantConfig;
import materia.machine.operator.wire.PendantProfile;
import materia.machine.operator.wire.PendantReasonText;
import std.bytes.Bytes;

/**
 * Turns an OperatorProfile into the integer form the cabinet controller runs. An axis becomes its
 * index in `profile.axes`, a machine condition becomes its fixed bit in the mask the controller
 * evaluates itself, and a jog rule's reason text becomes an id into a
 * table of status lines. Units: `stepUnits` is the distance per wheel count for x1, x10 and x100
 * in the controller's integer position units.
 */
class PendantCompiler {
  public static inline final UNUSED:Int = 255;
  public static inline final MAX_RULES:Int = 8;

  public static function compile(p:OperatorProfile,
      stepUnits:Array<Int>, timeoutMs:Int, hostTimeoutMs:Int):CompiledPendant {
    if (p == null) throw "A profile is required";
    if (stepUnits == null || stepUnits.length != 3) throw "Three step sizes are required";
    for (u in stepUnits) {
      if (u <= 0) throw "Step sizes must be positive";
    }
    if (timeoutMs < 1 || timeoutMs > 1000) throw "Timeout must be 1 to 1000 ms";
    if (hostTimeoutMs < 1 || hostTimeoutMs > 5000) throw "Host timeout must be 1 to 5000 ms";
    if (p.axes.length >= UNUSED) throw "Too many axes for a pendant profile";
    if (p.jogRules.length > MAX_RULES) throw "Too many jog rules";

    final record = PendantProfile();
    final indexOf = function(id:String):Int {
      for (i in 0...p.axes.length) {
        if (p.axes[i].id == id) return i;
      }
      throw 'Unknown axis $id';
    };
    for (i in 0...OperatorProfile.PENDANT_POSITIONS) {
      final id = p.pendantAxes[i];
      record.axes[i] = id == null ? UNUSED : indexOf(id);
    }
    final reasons:Array<String> = [];
    record.rule_count = p.jogRules.length;
    for (i in 0...p.jogRules.length) {
      final rule = p.jogRules[i];
      var reason = reasons.indexOf(rule.reason);
      if (reason < 0) {
        reason = reasons.length;
        reasons.push(rule.reason);
      }
      if (reason >= MAX_RULES) throw "Too many distinct jog refusal texts";
      record.rule_axis[i] = indexOf(rule.axis);
      record.rule_condition[i] = conditionId(rule.blockedWhen);
      record.rule_reason[i] = reason;
    }
    record.has_spindle = p.hasSpindle ? 1 : 0;
    record.spindle_key = UNUSED;
    for (i in 0...p.keys.length) {
      if (p.keys[i].action == SpindleJog) record.spindle_key = i;
    }
    for (i in 0...3) record.step_units[i] = stepUnits[i];
    record.timeout_ms = timeoutMs;
    record.host_timeout_ms = hostTimeoutMs;

    final texts:Array<Bytes> = [];
    for (i in 0...reasons.length) {
      final text = PendantReasonText();
      text.index = i;
      fill(text.text, reasons[i]);
      texts.push(text.encode());
    }
    final labels:Array<Bytes> = [];
    for (position in 1...OperatorProfile.PENDANT_POSITIONS + 1) {
      final entry = PendantConfig {kind = ConfigKind.axis, index = position};
      fill(entry.text, p.pendantLabel(position));
      labels.push(entry.encode());
    }
    for (i in 0...OperatorProfile.KEYS) {
      final entry = PendantConfig {kind = ConfigKind.key, index = i};
      fill(entry.text, p.keys[i].label);
      labels.push(entry.encode());
    }
    return CompiledPendant(record.encode(), texts, reasons, labels);
  }

  /** The bit in the controller's active-condition mask; matches OperatorCondition in operator.wire.idl. */
  static function conditionId(c:OperatorCondition):Int return switch c {
    case GearboxEngaged:
      0;
    case DoorOpen:
      1;
    case SpindleRunning:
      2;
    case ProgramRunning:
      3;
  };

  static function fill(target:Array<Int>, text:String):Void {
    final bytes = text.utf8Bytes();
    for (i in 0...bytes.length) target[i] = bytes.get(i);
  }
}
