package materia.process;

import materia.process.tool.WeldFault;
import materia.process.tool.WeldSensor;
import materia.process.tool.WeldSensor.WeldReading;
import std.thread.Guarded;
import std.thread.Semaphore;
#if !wasm
import std.thread.Thread;
#end

private class WelderOwnerState {
  public var closing = false;
  public var closed = false;
  public var inhibited = true;
  public var stopPending = true;
  public var desiredArc = false;
  public var desiredWire = 0.0;
  public var desiredVoltage = 0.0;
  public var changed = true;
  public var initialized = false;
  public var failure:Null<String> = null;
  public var latest:WeldReading = WeldSensor.idle();

  public function new() {}

  public function inhibit():Void {
    inhibited = true;
    desiredArc = false;
    desiredWire = 0.0;
    stopPending = true;
    changed = true;
  }
}

/** One transport owner, independent of planning. Its mailbox holds only the latest desired state. */
class WelderDeviceOwner implements WelderOutputs implements WelderFeedback implements std.Disposable {
  final device:PolledWelderDevice;
  final clock:() -> Float;
  final period:Float;
  final state = Guarded(WelderOwnerState());
  final ended = Semaphore();

  public function new(device:PolledWelderDevice, clock:() -> Float, period:Float = 0.005) {
    if (device == null || clock == null || !Math.isFinite(period) || period <= 0.0
      || period > 0.05) {
      throw "Welder owner needs a device, monotonic clock and bounded polling period";
    }
    this.device = device;
    this.clock = clock;
    this.period = period;
    #if wasm
    throw "Welder device owner requires a threaded host";
    #else
    Thread.spawn("WelderDeviceOwner", run);
    #end
  }

  public function ready():Bool
    return state.with(s -> s.initialized && s.failure == null && !s.closed && !s.closing);

  public function faultDetail():Null<String> return state.with(s -> s.failure);

  public function reading():WeldReading {
    return state.with(s -> {
      var value = s.latest;
      if (s.failure != null && value.fault == WeldFault.None) value = value with {fault: WeldFault.ArcLost};
      value;
    });
  }

  /** Explicit rearming only; clearing device feedback never replays an old ignition request. */
  public function reset():Void {
    state.withVoid(s -> {
      if (!s.initialized || s.latest.fault != WeldFault.None || s.closing || s.closed || s.latest.arc) {
        throw "Welder owner cannot reset until its device is ready and safe";
      }
      s.failure = null;
      s.inhibited = false;
      s.desiredArc = false;
      s.desiredWire = 0.0;
      s.changed = true;
    });
  }

  public function setArc(on:Bool):Void {
    state.withVoid(s -> {
      if (on && (s.inhibited || s.failure != null || s.closing || s.closed)) throw "Welder owner is inhibited";
      s.desiredArc = on;
      s.changed = true;
    });
  }

  public function setWireSpeed(value:Float):Void {
    if (!Math.isFinite(value) || value < 0.0) throw "Invalid welding wire speed";
    state.withVoid(s -> {
      s.desiredWire = s.inhibited || s.closing || s.closed ? 0.0 : value;
      s.changed = true;
    });
  }

  public function setVoltage(value:Float):Void {
    if (!Math.isFinite(value) || value < 0.0) throw "Invalid welding voltage";
    state.withVoid(s -> {
      s.desiredVoltage = value;
      s.changed = true;
    });
  }

  public function safe():Void state.withVoid(s -> s.inhibit());

  /** Wait for acknowledged off, or close the link after a bounded shutdown attempt. */
  public function close():Void {
    final alreadyClosed = state.with(s -> {
      if (s.closed) return true;
      if (s.closing) throw "Welder owner close already in progress";
      s.closing = true;
      s.inhibit();
      false;
    });
    if (alreadyClosed) return;
    ended.acquire();
  }

  public function dispose():Void {
    close();
  }

  function run():Void {
    defer ended.release();
    var until = -1.0;
    var previous = -1.0;
    try {
      while (true) {
        // Device calls are nonblocking. Holding this lock also makes stop atomic
        // against applying the mailbox: no copied ignition can outlive a stop.
        final done = state.with(s -> {
          final now = clock();
          if (!Math.isFinite(now) || now < 0.0 || now < previous) throw "Welder owner clock moved backwards";
          previous = now;
          if (s.closing && until < 0.0) until = now + 2.0;
          if (s.stopPending) {
            device.safe();
            s.stopPending = false;
          }
          if (s.changed && device.ready() && s.failure == null) {
            final output = device.outputs();
            output.setVoltage(s.desiredVoltage);
            output.setWireSpeed(s.inhibited ? 0.0 : s.desiredWire);
            output.setArc(!s.inhibited && s.desiredArc);
            s.changed = false;
          }
          device.poll(now);
          s.latest = device.feedback().reading();
          if (!WeldSensor.valid(WeldSensor.values(s.latest))) throw "Welder owner received malformed feedback";
          s.initialized = device.ready();
          final detail = device.faultDetail();
          if (detail != null || s.latest.fault != WeldFault.None) {
            if (s.failure == null) {
              s.failure = detail ?? "Welder device fault";
              s.inhibit();
            }
          }
          s.closing && (device.safeAcknowledged() || now >= until);
        });
        if (done) break;
        std.time.Clock.sleep(period);
      }
    } catch (error:Exception) {
      state.withVoid(s -> {
        s.failure = '$error';
        s.inhibit();
        s.latest = WeldSensor.idle(WeldFault.ArcLost);
      });
      try device.safe() catch (safeError:Exception) {
        final safeDetail = 'safe failed: ${safeError}';
        _ = std.io.Stdio.stderr().writeText('WelderDeviceOwner: $safeDetail\n');
        state.withVoid(s -> {
          s.failure = s.failure == null ? safeDetail : '${s.failure} ($safeDetail)';
        });
      }
    }
    try device.close() catch (closeError:Exception) {
      final closeDetail = 'close failed: ${closeError}';
      _ = std.io.Stdio.stderr().writeText('WelderDeviceOwner: $closeDetail\n');
      state.withVoid(s -> {
        s.failure = s.failure == null ? closeDetail : '${s.failure} ($closeDetail)';
        s.inhibit();
        if (s.latest.fault == WeldFault.None) {
          s.latest = WeldSensor.idle(WeldFault.ArcLost);
        }
      });
    }
    state.withVoid(s -> s.closed = true);
  }
}
