package tests;

import materia.robot.core.SensorFrame;
import materia.robot.tool.ClockedChangerLock;
import materia.robot.tool.ClockedChangerLock.ChangerFeedbackImage;
import materia.robot.tool.Tool;
import materia.robot.tool.ToolChangeTransaction;
import materia.robot.tool.ToolChangeTransaction.ToolChangePhase;
import materia.robot.tool.ToolRuntime;
import materia.robot.tool.ToolRuntimeSelection;
import materia.spatial.Transform3;
import std.Int64;

class ClockedChangerTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(reason:String, action:() -> Void):Void {
    var message:Null<String> = null;
    try action() catch (error:Exception) message = '$error';
    check(message != null && message.contains(reason), 'Expected "$reason", got "$message"');
  }

  static function image(code:Int, locked:Bool, stamp:Int, sequence:Int, ?now:Int):ChangerFeedbackImage {
    final values = [locked ? 1.0 : 0.0, (code & 1) != 0 ? 1.0 : 0.0, (code & 2) != 0 ? 1.0 : 0.0];
    final names = ["locked", "id-0", "id-1"];
    return {
      sourceClockId: "plc",
      sourceTimestampNs: Int64.ofInt(now ?? stamp),
      frames: [for (i in 0...3) SensorFrame(names[i], "digital_input", "changer", Int64.ofInt(sequence),
        Int64.ofInt(stamp), [values[i]], {
          linkId: "",
          sourceClockId: "plc"
        })]
    };
  }

  public static function run():Int {
    checks = 0;
    var input = image(1, true, 900, 1, 1000);
    final commands:Array<Bool> = [];
    final lock = ClockedChangerLock("locked",
      ["id-0", "id-1"],
      [1 => "a", 2 => "b"],
      Int64.ofInt(100),
      () -> input,
      (on, _) -> commands.push(on));
    final observed = lock.observation();
    check(observed.locked && observed.toolId == "a" && observed.sourceTimestampNs == Int64.ofInt(900),
      "Freshness includes the commissioned boundary and retains the acquisition time");
    final selection = ToolRuntimeSelection();
    final a = ToolRuntime(Tool("a", "a", Transform3.identity()), null, null, null, null, null,
      {lock: lock, toolId: "a"});
    final b = ToolRuntime(Tool("b", "b", Transform3.identity()), null, null, null, null, null,
      {lock: lock, toolId: "b"});
    selection.select(a, Int64.ofInt(1000), "plc");
    final transaction = ToolChangeTransaction(selection, [a, b], Int64.ofInt(100));
    transaction.begin("b", Int64.ofInt(1000), "plc");
    check(commands.length == 1 && !commands[0] && lock.observation().locked,
      "Unlock output cannot manufacture measured unlocked feedback");
    refuses("locked", () -> transaction.confirmUnlocked(Int64.ofInt(1000)));
    input = image(1, false, 1001, 2);
    transaction.confirmUnlocked(Int64.ofInt(1001));
    input = image(0, false, 1002, 3);
    transaction.confirmDetached(Int64.ofInt(1002));
    input = image(1, false, 1003, 4);
    refuses("b", () -> transaction.confirmAttached(Int64.ofInt(1003)));
    check(transaction.phase == OutgoingDetached, "Wrong measured identity retains the retryable detached phase");
    input = image(2, false, 1004, 5);
    transaction.confirmAttached(Int64.ofInt(1004));
    check(commands.length == 2 && commands[1] && !lock.observation().locked,
      "Lock output cannot manufacture measured locked feedback");
    refuses("lock", () -> transaction.confirmLocked(Int64.ofInt(1004)));
    input = image(2, true, 1005, 6);
    transaction.confirmLocked(Int64.ofInt(1005));
    check(transaction.phase == Complete && selection.active() == b,
      "Only fresh measured attachment and lock complete the exchange");
    input = image(2, true, 900, 6, 1005);
    refuses("stale", () -> lock.observation());
    input = image(2, true, 1005, 6);
    input.frames.shift();
    refuses("missing input", () -> lock.observation());
    input = image(2, true, 1005, 6);
    input.frames[1] = SensorFrame("id-0", "digital_input", "changer", Int64.ofInt(7), Int64.ofInt(1005), [0], {
      linkId: "",
      sourceClockId: "plc"
    });
    refuses("conflicting", () -> lock.observation());
    input = image(2, true, 1005, 6);
    input = {
      frames: input.frames,
      sourceClockId: "wrong-clock",
      sourceTimestampNs: input.sourceTimestampNs
    };
    refuses("wrong source clock", () -> lock.observation());
    input = image(2, true, 1006, 7, 1005);
    refuses("invalid acquisition clock", () -> lock.observation());
    input = image(3, true, 1006, 7);
    refuses("unknown tool identity", () -> lock.observation());
    input = image(0, true, 1006, 7);
    refuses("locked with an empty", () -> lock.observation());
    input = image(2, true, 1004, 7, 1006);
    refuses("backwards", () -> lock.observation());
    input = image(2, true, 1006, 5);
    refuses("backwards", () -> lock.observation());
    input = image(1, true, 1005, 6, 1006);
    refuses("conflicts with", () -> lock.observation());
    input = image(2, true, 1006, 7);
    check(lock.observation().toolId == "b", "Rejected input images do not corrupt the last accepted acquisition");
    input = image(2, true, 1005, 7);
    refuses("backwards", () -> lock.observation());
    input = image(2, true, 1008, 8);
    input = {
      frames: [for (frame in input.frames) SensorFrame(frame.sensorId, "presence_input", frame.frameId, frame.sequence,
        frame.sourceTimestampNs, frame.values.toArray(), {
          linkId: "",
          sourceClockId: frame.sourceClockId
        })],
      sourceClockId: input.sourceClockId,
      sourceTimestampNs: input.sourceTimestampNs
    };
    check(lock.observation().toolId == "b",
      "Commissioned local discrete sensors share the same clocked digital contract");
    println('Clocked changer feedback passed ($checks checks)');
    return checks;
  }
}
