package materia.process.screwdriving;

import materia.process.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import std.thread.Guarded;
import std.thread.Semaphore;
#if !wasm
import std.thread.Thread;
#end

private enum ScrewdriverRequest {
  Program(slot:Int);
  Start(on:Bool);
  Reverse(on:Bool);
  Vacuum(on:Bool);
}

private class ScrewdriverOwnerState {
  public final requests:Array<ScrewdriverRequest> = [];
  public var latest:ScrewdriverReading = ScrewdriverSensor.idle();
  public var source:Null<ScrewdriverAcquisition> = null;
  public var available = false;
  public var armed = false;
  public var stopPending = true;
  public var closing = false;
  public var closed = false;
  public var failure:Null<String> = null;

  public function new() {}

  public function inhibit():Void {
    requests.splice(0, requests.length);
    stopPending = true;
    available = false;
    armed = false;
  }
}

/** One controller owner keeps acquisition and watchdog polling independent of planning.
    A stop discards pending drive requests. Faults require a new owner, never replay. */
class ScrewdriverDeviceOwner implements ScrewdriverOutputs implements ScrewdriverFeedback implements ScrewdriverDeviceControl implements ScrewdriverAcquisitionSource implements std.Disposable {
  final device:PolledScrewdriverDevice;
  final clock:() -> Float;
  final period:Float;
  final publish:Null<(ScrewdriverAcquisition) -> Void>;
  final state = Guarded(ScrewdriverOwnerState());
  final ended = Semaphore();

  public function new(device:PolledScrewdriverDevice,
      clock:() -> Float,
      period:Float = 0.005,
      publish:Null<(ScrewdriverAcquisition) -> Void> = null) {
    if (device == null || clock == null || !Math.isFinite(period) || period <= 0
      || period > 0.05) {
      throw "Screwdriver owner needs a device, monotonic clock and bounded polling period";
    }
    this.device = device;
    this.clock = clock;
    this.period = period;
    this.publish = publish;
    #if wasm
    throw "Screwdriver device owner requires a threaded host";
    #else
    Thread.spawn("ScrewdriverDeviceOwner", run);
    #end
  }

  public function ready():Bool
    return state.with(s -> s.available && s.failure == null && !s.closing && !s.closed);

  public function faultDetail():Null<String> return state.with(s -> s.failure);

  public function reading():ScrewdriverReading return state.with(s -> s.latest);

  public function acquisition():Null<ScrewdriverAcquisition> {
    return state.with(s -> {
      final value = s.source;
      value == null ? null : copyAcquisition(value);
    });
  }

  function enqueue(request:ScrewdriverRequest, active:Bool):Void {
    state.withVoid(s -> {
      if (s.closed || s.closing || s.failure != null || (active && !s.available) || s.requests.length >= 64) {
        throw "Screwdriver owner cannot accept this output request";
      }
      s.requests.push(request);
      if (request is Program(_)) {
        s.available = false;
        s.armed = true;
      }
    });
  }

  public function selectProgram(slot:Int):Void {
    if (slot <= 0) throw "Screwdriver owner needs a positive program slot";
    enqueue(Program(slot), false);
  }

  public function start(on:Bool):Void enqueue(Start(on), on);
  public function reverse(on:Bool):Void enqueue(Reverse(on), on);
  public function vacuum(on:Bool):Void enqueue(Vacuum(on), on);

  /** Discard queued outputs and stop drive, retaining the held screw's vacuum. */
  public function safe():Void state.withVoid(s -> s.inhibit());

  public function close():Void {
    final alreadyClosed = state.with(s -> {
      if (s.closed) return true;
      if (s.closing) throw "Screwdriver owner close already in progress";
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
    var previous = -1.0;
    var until = -1.0;
    try {
      while (true) {
        final done = state.with(s -> {
          final now = clock();
          if (!Math.isFinite(now) || now < 0 || now < previous) throw "Screwdriver owner clock moved backwards";
          previous = now;
          if (s.closing && until < 0) until = now + 2.0;
          if (s.stopPending) {
            device.safe();
            s.stopPending = false;
          }
          final output = device.outputs();
          while (s.requests.length > 0) {
            final request = s.requests.shift();
            if (request != null) {
              switch request {
                case Program(slot):
                  output.selectProgram(slot);
                case Start(on):
                  output.start(on);
                case Reverse(on):
                  output.reverse(on);
                case Vacuum(on):
                  output.vacuum(on);
              }
            }
          }
          device.poll(now);
          s.latest = device.feedback().reading();
          if (!ScrewdriverSensor.valid(ScrewdriverSensor.values(s.latest)))
            throw "Screwdriver owner received malformed feedback";
          final detail = device.faultDetail();
          if (detail != null) throw detail;
          final acquired = device.acquisition();
          if (acquired != null) {
            s.source = copyAcquisition(acquired);
            if (publish != null) publish(copyAcquisition(acquired));
          }
          s.available = s.armed && device.ready();
          final stopped = device.safeAcknowledged();
          if (s.closing && !stopped && now >= until) s.failure = "Screwdriver shutdown was not acknowledged";
          s.closing && (stopped || now >= until);
        });
        if (done) break;
        std.time.Clock.sleep(period);
      }
    } catch (error:Exception) {
      state.withVoid(s -> {
        s.failure = '$error';
        s.inhibit();
      });
      try device.safe() catch (_:Exception) {
        // Best-effort safe command during fault shutdown; failure is already recorded.
      }
    }
    try device.close() catch (_:Exception) {
      // Best-effort close on owner thread teardown; closed state is marked below.
    }
    state.withVoid(s -> {
      s.closed = true;
      s.available = false;
    });
  }

  static function copyAcquisition(value:ScrewdriverAcquisition):ScrewdriverAcquisition return {
    sequence: value.sequence,
    acquiredAt: value.acquiredAt,
    clockId: value.clockId,
    values: value.values.copy()
  };
}
