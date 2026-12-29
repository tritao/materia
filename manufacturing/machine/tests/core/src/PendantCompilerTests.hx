import materia.machine.operator.OperatorAxis;
import materia.machine.operator.OperatorFrame;
import materia.machine.operator.OperatorKey;
import materia.machine.operator.OperatorProfile;
import materia.machine.operator.PendantCompiler;
import materia.machine.operator.ReferenceOperatorProfiles;
import materia.machine.operator.wire.OperatorState;
import materia.machine.operator.wire.PendantConfig;
import materia.machine.operator.wire.PendantEvent;
import materia.machine.operator.wire.PendantProfile;
import materia.machine.operator.wire.PendantState;
import std.bytes.Bytes;

class PendantCompilerTests {
  static function rejects(message:String, body:() -> Void):Void {
    var failed = false;
    try body() catch (_:Exception) failed = true;
    if (!failed) throw 'Expected rejection: $message';
  }
  static function hex(b:Bytes):String {
    final digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
    var out = "";
    for (i in 0...b.length) out += digits[b.get(i) >> 4] + digits[b.get(i) & 15];
    return out;
  }
  static function join(list:Array<Bytes>):String return list.length == 0 ? "-" : [for (b in list) hex(b)].join(";");
  static function digestHex(d:Int):String {
    final digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
    var out = "";
    for (i in 0...8) out += digits[(d >> (28 - i * 4)) & 15];
    return out;
  }
  /** The shared vector file is read by the Rust tests too; walk up from the working directory to find it. */
  static function vectorPath(name:String = "profiles"):String {
    var dir = std.fs.Files.workingDirectory().toString();
    for (_ in 0...8) {
      final path = dir + "/manufacturing/machine/operator_link/vectors/" + name + ".txt";
      if (std.fs.Files.metadata(dir + "/manufacturing/machine/operator_link").isOk()) return path;
      dir = dir + "/..";
    }
    throw "Cannot find manufacturing/machine/operator_link";
  }
  static function line(name:String, p:OperatorProfile):String {
    final c = PendantCompiler.compile(p, [1, 10, 100], 50, 250);
    return [name, digestHex(c.digest), hex(c.profile), join(c.reasons), join(c.labels)].join(" ");
  }

  static function check(name:String, content:String):Void {
    final path = vectorPath(name);
    if (std.process.Environment.variable("PENDANT_VECTORS") == "write") std.fs.Files.writeText(path, content).unwrap();
    else if (!std.fs.Files.metadata(path).isOk() || std.fs.Files.readText(path).unwrap()
      != content) {
      throw 'Compiled output differs from operator_link/vectors/$name.txt; run with PENDANT_VECTORS=write after reviewing:\n'
        + content;
    }
  }

  public static function run():Void {
    // The generated wire class pins the same bytes as the Rust codec test.
    final s = PendantState {sequence = 0x1234, wheel_delta = -2, position = 11, step = 2, buttons = 0x2A, flags = 1};
    final b = s.encode();
    final expected = [0x34, 0x12, 0xFE, 0xFF, 0x0B, 0x02, 0x2A, 0x01];
    for (i in 0...8) {
      if (b.get(i) != expected[i]) throw 'State byte $i is ${b.get(i)}';
    }
    final back = PendantState.decode(b);
    if (back.sequence != 0x1234 || back.wheel_delta != -2 || back.position != 11) throw "State round trip";
    s.position = 12;
    rejects("position constraint on encode", () -> s.encode());
    final bad = Bytes.alloc(8);
    bad.blit(0, b, 0, 8);
    bad.set(7, 4);
    rejects("flags mask on decode", () -> PendantState.decode(bad));
    final config = PendantConfig();
    config.kind = 2;
    rejects("unknown config kind", () -> config.encode());
    final negative = PendantProfile {
      axes = [for (_ in 0...11) 255],
      timeout_ms = 50,
      host_timeout_ms = 250,
      step_units = [-1, 10, 100]
    };
    final decoded = PendantProfile.decode(negative.encode());
    if (decoded.step_units[0] != -1 || decoded.step_units[2] != 100) throw "Signed 32-bit round trip";

    // Compilation: axes by index, conditions by bit, reasons by id.
    final hobber = PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 50, 250);
    final record = PendantProfile.decode(hobber.profile);
    if (record.axes[0] != 2
      || record.axes[4] != 1 || record.axes[5] != 0 || record.axes[6] != 255) {
      throw "Axis indices";
    }
    if (record.rule_count != 2 || record.rule_axis[0] != 1 || record.rule_axis[1] != 0 || record.rule_condition[0] != 0
      || record.rule_reason[0] != 0 || record.rule_reason[1] != 0 || record.rule_axis[2] != 0) {
      throw "Rules";
    }
    if (hobber.reasons.length != 1 || hobber.labels.length != 14) throw "Reasons and labels";
    if (record.spindle_key != 1 || record.has_spindle != 1 || record.timeout_ms != 50) throw "Spindle key and timeout";
    final plain = OperatorProfile("plain", {
      axes: [OperatorAxis("x", "X")],
      pendantAxes: ["x", null, null, null, null, null, null, null, null, null, null],
      keys: [OperatorKey(Unused, ""), OperatorKey(Unused, ""), OperatorKey(Unused, "")],
      modes: [Auto, Jog],
      hasSpindle: false,
      hasDoor: false,
      jogRules: []
    });
    final none = PendantCompiler.compile(plain, [1, 10, 100], 50, 250);
    if (PendantProfile.decode(none.profile).spindle_key != 255) throw "No spindle key";
    final same = PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 50, 250);
    final other = PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 60, 250);
    if (same.digest != hobber.digest || other.digest == hobber.digest) throw "Digest follows content";
    rejects("zero step", () -> PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [0, 10, 100], 50, 250));
    rejects("host timeout", () -> PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 50, 0));
    if (record.host_timeout_ms != 250) throw "Host timeout";
    rejects("timeout", () -> PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 0, 250));

    // Operator frames: layout, CRC and damage detection.
    final state = OperatorState {sequence = 7, jog_allowed = 1};
    final framed = OperatorFrame(OperatorFrame.STATE, state.encode()).encode();
    if (framed.length != 16 || framed.get(0) != 0x4F || framed.get(4) != 4 || framed.get(6) != 4) throw "Frame layout";
    if (OperatorFrame.crc32(Bytes.ofString("123456789"), 9) != -873187034) throw "CRC check value"; // 0xCBF43926
    final parsed = OperatorFrame.decode(framed);
    if (parsed.type != OperatorFrame.STATE
      || OperatorState.decode(parsed.payload).sequence != 7) {
      throw "Frame round trip";
    }
    final damaged = Bytes.alloc(framed.length);
    damaged.blit(0, framed, 0, framed.length);
    damaged.set(8, 9);
    rejects("frame CRC", () -> OperatorFrame.decode(damaged));
    rejects("wrong payload size", () -> OperatorFrame(OperatorFrame.STATE, Bytes.alloc(3)));
    rejects("unknown type", () -> OperatorFrame(9, Bytes.alloc(4)));

    // Shared vectors: the Rust tests decode these same bytes. Set PENDANT_VECTORS=write to refresh.
    final lines = [
      line("drill-tap", ReferenceOperatorProfiles.drillTap()),
      line("hobber", ReferenceOperatorProfiles.hobber())
    ].join("\n") + "\n";
    final h = PendantCompiler.compile(ReferenceOperatorProfiles.hobber(), [1, 10, 100], 50, 250);
    final event = PendantEvent {
      sequence = 9,
      axis = 2,
      flags = 1,
      distance = -50,
      pressed = 8,
      refusal = 6,
      reason = 0
    };
    final frames = [
      "state-allowed " + hex(framed),
      "event-move " + hex(OperatorFrame(OperatorFrame.EVENT, event.encode()).encode()),
      "profile-hobber " + hex(OperatorFrame(OperatorFrame.PROFILE, h.profile).encode()),
      "reason-hobber-0 " + hex(OperatorFrame(OperatorFrame.REASON_TEXT, h.reasons[0]).encode()),
      "config-hobber-axis-5 " + hex(OperatorFrame(OperatorFrame.CONFIG, h.labels[4]).encode())
    ].join("\n") + "\n";
    check("profiles", lines);
    check("frames", frames);
    trace("pendant compiler tests passed");
  }
  public static function main():Void run();
}
