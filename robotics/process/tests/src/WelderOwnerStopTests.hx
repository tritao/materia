import materia.process.PolledWelderDevice;
import materia.process.WelderDeviceOwner;
import materia.process.WelderFeedback;
import materia.process.WelderOutputs;
import materia.process.tool.WeldFault;
import materia.process.tool.WeldSensor;
import materia.process.tool.WeldSensor.WeldReading;

private class FailingStopWelderDevice implements PolledWelderDevice implements WelderOutputs implements WelderFeedback {
  public var safeCalls:Int = 0;
  public var closeCalls:Int = 0;
  var pollCalls:Int = 0;

  public function new(public var failOnPoll:Bool, public var failOnSafe:Bool, public var failOnClose:Bool) {}

  public function outputs():WelderOutputs return this;
  public function feedback():WelderFeedback return this;
  public function setArc(on:Bool):Void {}
  public function setWireSpeed(metresPerMinute:Float):Void {}
  public function setVoltage(volts:Float):Void {}
  public function reading():WeldReading return WeldSensor.idle();
  public function ready():Bool return true;
  public function faultDetail():Null<String> return null;
  public function safeAcknowledged():Bool return true;

  public function poll(now:Float):Void {
    pollCalls++;
    if (failOnPoll && pollCalls >= 1) throw "poll transport lost";
  }

  public function safe():Void {
    safeCalls++;
    if (failOnSafe && safeCalls >= 2) throw "safe write failed";
  }

  public function close():Void {
    closeCalls++;
    if (failOnClose) throw "close handle failed";
  }
}

class WelderOwnerStopTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw 'WelderOwnerStopTests: $message';
  }

  public static function run():Void {
    // 1. Fault-path safe() and close() failures are recorded in faultDetail() rather than swallowed.
    var time = 0.0;
    final device = FailingStopWelderDevice(true, true, true);
    final owner = WelderDeviceOwner(device, () -> {
      time += 0.005;
      return time;
    }, 0.002);
    final deadline = std.time.Clock.unixTime() + 2.0;
    while (device.closeCalls == 0 && std.time.Clock.unixTime() < deadline) std.time.Clock.sleep(0.005);
    owner.close();
    final detail = owner.faultDetail();
    if (detail == null) throw "WelderOwnerStopTests: faultDetail must be populated when poll/safe/close fail";
    check(detail.contains("poll transport lost"), 'expected poll error in "$detail"');
    check(detail.contains("safe failed: safe write failed"), 'expected safe error in "$detail"');
    check(detail.contains("close failed: close handle failed"), 'expected close error in "$detail"');
    check(owner.reading().fault == WeldFault.ArcLost, "reading().fault must latch on failure");

    // 2. Clean shutdown close() failure is also recorded in faultDetail() and reading().fault.
    var closeTime = 0.0;
    final closeFailDevice = FailingStopWelderDevice(false, false, true);
    final closeOwner = WelderDeviceOwner(closeFailDevice, () -> {
      closeTime += 0.005;
      return closeTime;
    }, 0.002);
    final readyDeadline = std.time.Clock.unixTime() + 2.0;
    while (!closeOwner.ready() && std.time.Clock.unixTime() < readyDeadline) std.time.Clock.sleep(0.005);
    closeOwner.close();
    final closeDetail = closeOwner.faultDetail();
    if (closeDetail == null || !closeDetail.contains("close failed: close handle failed")) {
      throw 'WelderOwnerStopTests: close() failure must not be swallowed (got "$closeDetail")';
    }
    check(closeOwner.reading().fault == WeldFault.ArcLost, "close() failure must latch fault");
  }
}
