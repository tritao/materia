package processkit;

import RobotKitRuntime;
import motionkit.event.EventValue;
import motionkit.program.MotionOp;
import motionkit.robot.ServoSession;
import robotkit.execution.FiredProcessEvent;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessTimedEvent;
import std.Int64;

/** Executes the shared welding engagement operations on the active servo stream.
 * Barriers begin at acknowledged output execution, on the robot source clock.
 * Motion stays with the tracking owner; move operations are deliberately rejected. */
class WeldServoSequence {
  public private(set) var completed:Bool = false;
  public private(set) var failure:Null<String> = null;
  final servo:ServoSession;
  final input:(String) -> Null<EventValue>;
  final acknowledgmentTimeout:Float;
  var ops:Array<MotionOp> = [];
  var cursor:Int = 0;
  var pending:Array<ProcessTimedEvent> = [];
  var pendingCursor:Int = 0;
  var queuedAt:Float = 0.0;
  var boundary:Float = 0.0;
  var active:Bool = false;

  public function new(servo:ServoSession, input:(String) -> Null<EventValue>, acknowledgmentTimeout:Float = 1.0) {
    if (servo == null || input == null || !(acknowledgmentTimeout > 0.0) || !Math.isFinite(acknowledgmentTimeout))
      throw "Weld servo sequence needs its stream, input reader and positive acknowledgment timeout";
    this.servo = servo;
    this.input = input;
    this.acknowledgmentTimeout = acknowledgmentTimeout;
  }

  public function start(operations:Array<MotionOp>):Void {
    if (active) throw "Weld servo sequence is already active";
    if (operations == null || operations.length > 256) throw "Invalid weld servo sequence";
    for (op in operations) {
      switch op {
        case SetOutput(_, _):
        case Dwell(seconds):
          if (!Math.isFinite(seconds) || seconds < 0) throw "Invalid weld servo dwell";
        case WaitInput(_, _, timeout):
          if (timeout == null || !Math.isFinite(timeout) || timeout <= 0)
            throw "Invalid weld servo input timeout";
        default:
          throw "Weld servo sequence accepts only outputs, waits and dwells";
      }
    }
    ops = operations.copy();
    cursor = 0;
    pending = [];
    pendingCursor = 0;
    completed = false;
    failure = null;
    active = true;
    boundary = now();
  }

  /** An interrupted motion owner has already discarded unsent events and
   * requested native cutoff. Drop this sequence before recovery acquisition. */
  public function cancel():Void {
    active = false;
    completed = false;
    ops = [];
    pending = [];
    pendingCursor = 0;
  }

  /** Drain records before acquisition, then supply this exclusive owner's
   * newly drained batches. Failure propagates to the owner for native abort. */
  public function update(batch:{events:Array<FiredProcessEvent>, overflow:Bool}):Void {
    if (!active) return;
    try {
      if (batch == null || batch.events == null || batch.overflow)
        throw "Weld servo output event records were lost";
      var records = batch.events;
      var time = now();
      if (pending.length > 0) {
        for (record in records) {
          if (record.cause != RobotKitRuntimeConstants.RK_EVENT_SCHEDULED) continue;
          var expected = pending[pendingCursor];
          if (record.channel != expected.channel || !same(record.value, expected.value)) continue;
          pendingCursor++;
          // Runtime owner time need not be the device/source clock. Start
          // conservatively when this source snapshot observes acknowledgment.
          boundary = time;
          if (pendingCursor == pending.length) break;
        }
        if (pendingCursor < pending.length) {
          if (time - queuedAt > acknowledgmentTimeout) throw "Weld servo output was not acknowledged";
          return;
        }
        pending = [];
        pendingCursor = 0;
      }
      while (cursor < ops.length) {
        switch ops[cursor] {
          case SetOutput(_, _):
            var events:Array<ProcessTimedEvent> = [];
            var consecutive = true;
            while (cursor < ops.length && consecutive) {
              switch ops[cursor] {
                case SetOutput(channel, value):
                  events.push(new ProcessTimedEvent(Int64.ofInt(0), channel, toRuntime(value)));
                  cursor++;
                default:
                  consecutive = false;
              }
            }
            servo.queueEvents(events);
            pending = events;
            queuedAt = time;
            return;
          case WaitInput(channel, predicate, timeout):
            var expected = switch predicate {
              case Equals(value): value;
            };
            var actual = input(channel);
            if (actual != null && same(toRuntime(actual), toRuntime(expected))) {
              cursor++;
              boundary = time;
            } else {
              if (timeout != null && time - boundary > timeout) throw 'Timed out waiting for $channel';
              return;
            }
          case Dwell(seconds):
            if (time - boundary + 1e-9 < seconds) return;
            cursor++;
            boundary = time;
          default:
            throw "Invalid weld servo sequence operation";
        }
      }
      active = false;
      completed = true;
    } catch (error:Exception) {
      failure = '$error';
      active = false;
      throw error;
    }
  }

  function now():Float return Int64.toFloat(servo.nowNs()) * 1e-9;

  static function toRuntime(value:EventValue):ProcessEventValue return switch value {
    case Digital(on): ProcessEventValue.Digital(on);
    case Analog(number): ProcessEventValue.Analog(number);
    case Process(command, argument): ProcessEventValue.Process(command, argument);
  };

  static function same(a:ProcessEventValue, b:ProcessEventValue):Bool return switch [a, b] {
    case [Digital(x), Digital(y)]: x == y;
    case [Analog(x), Analog(y)]: x == y;
    case [Process(x, u), Process(y, v)]: x == y && u == v;
    default: false;
  };
}
